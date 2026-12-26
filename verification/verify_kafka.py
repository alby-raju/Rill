#!/usr/bin/env python3
"""Exercise Rill from a checkout against a temporary loopback Apache Kafka 4.4.0 node."""

import argparse
import hashlib
import json
import os
import re
import socket
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# https://downloads.apache.org/kafka/4.4.0/kafka_2.13-4.4.0.tgz.sha512
SHA512 = (
    "f5ceba8a265ab6bb2d68362b1f6859a95e15d60ef92ba83b43fdf065b557dc18"
    "e98d6383c15b9977320e25b3a2c8b6f11decb17b0fa6c0f163423793a0eb95cb"
)
TOPIC = "rill-acceptance"
GROUP = "rill-test-observer"


def stage(archive, directory):
    # Verify the exact bytes being extracted. Never fetch or install dependencies.
    digest = hashlib.sha512()
    tarball = directory / "kafka.tgz"
    with archive.open("rb") as source, tarball.open("xb") as output:
        while block := source.read(1024 * 1024):
            digest.update(block)
            output.write(block)
            if output.tell() > 150 * 1024 * 1024:
                raise ValueError("Kafka archive exceeds 150 MiB.")
    if digest.hexdigest() != SHA512:
        raise ValueError("Archive differs from the Apache Kafka 4.4.0 Scala 2.13 SHA-512.")
    subprocess.run(["/usr/bin/tar", "-xzf", tarball], cwd=directory, check=True, timeout=30)
    return directory / "kafka_2.13-4.4.0/bin"


def run(directory, archive, java_home):
    binaries = stage(archive, directory)
    env = {
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": str(directory),
        "TMPDIR": str(directory),
        "JAVA_HOME": str(java_home.resolve(strict=True)),
        "KAFKA_HEAP_OPTS": "-Xms128m -Xmx512m",
        "LOG_DIR": str(directory / "logs"),
    }
    with socket.socket() as first, socket.socket() as second:
        first.bind(("127.0.0.1", 0))
        second.bind(("127.0.0.1", 0))
        port = first.getsockname()[1]
        controller = second.getsockname()[1]
    endpoint = f"127.0.0.1:{port}"
    control = f"127.0.0.1:{controller}"
    config = directory / "server.properties"
    config.write_text(
        f"""process.roles=broker,controller
node.id=1
controller.quorum.bootstrap.servers={control}
listeners=PLAINTEXT://{endpoint},CONTROLLER://{control}
advertised.listeners=PLAINTEXT://{endpoint},CONTROLLER://{control}
controller.listener.names=CONTROLLER
inter.broker.listener.name=PLAINTEXT
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
log.dirs={directory}/data
offsets.topic.replication.factor=1
offsets.topic.num.partitions=1
auto.create.topics.enable=false
""",
        encoding="utf-8",
    )

    def tool(name, *args, data=None):
        process = subprocess.run(
            [binaries / f"kafka-{name}.sh", *args],
            cwd=directory,
            env=env,
            capture_output=True,
            text=True,
            input=data,
            timeout=45,
        )
        if process.returncode:
            raise RuntimeError(f"Kafka {name} failed. " + process.stderr[-1024:])
        return process.stdout.strip()

    cluster = tool("storage", "random-uuid")
    tool("storage", "format", "--standalone", "-t", cluster, "-c", config)
    with (directory / "broker.log").open("wb") as log:
        broker = subprocess.Popen(
            [binaries / "kafka-server-start.sh", config],
            cwd=directory,
            env=env,
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        try:
            for _ in range(300):
                if broker.poll() is not None:
                    raise RuntimeError("Isolated Kafka exited during startup.")
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                        break
                except OSError:
                    time.sleep(0.1)
            else:
                raise TimeoutError("Kafka did not open its loopback listener.")
            bootstrap = ["--bootstrap-server", endpoint]
            topic = [*bootstrap, "--topic", TOPIC]
            tool("topics", *topic, "--create", "--partitions", "1", "--replication-factor", "1")
            tool("console-producer", *topic, "--sync", data="before-start\n")
            if tool("get-offsets", *topic, "--time", "latest") != f"{TOPIC}:0:1":
                raise RuntimeError("The pre-existing record is missing.")

            case = (
                "KafkaSessionTests/testKafkaAcknowledgedPublishAndLatestConsumeOnNativeMockBroker"
            )
            test = subprocess.run(
                ["swift", "test", "--filter", case],
                cwd=ROOT,
                text=True,
                env={**os.environ, "RILL_LOCAL_KAFKA_PORT": str(port)},
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                timeout=240,
            )
            captured = re.findall(r"RILL_LOCAL_KAFKA_OK sent=(\d+) received=(\d+)", test.stdout)
            if test.returncode or len(captured) != 1:
                raise RuntimeError("Live Swift test failed. " + test.stdout[-2048:])
            sent, received = map(int, captured[0])
            if broker.poll() is not None or not 2 <= received <= sent <= 41:
                raise RuntimeError("Kafka failed or the live delivery counts were invalid.")
            if tool("get-offsets", *topic, "--time", "latest") != f"{TOPIC}:0:{sent + 1}":
                raise RuntimeError("The broker log does not match acknowledged publishes.")
            replay = tool(
                "console-consumer",
                *topic,
                "--partition",
                "0",
                "--offset",
                "earliest",
                "--timeout-ms",
                "10000",
                "--max-messages",
                str(sent + 1),
                "--command-property",
                "enable.auto.commit=false",
            )
            expected = ["before-start"] + [f"fresh-{index}" for index in range(1, sent + 1)]
            if replay.splitlines() != expected:
                raise RuntimeError("Independent Apache replay differed from acknowledged messages.")
            control_group = "rill-positive-control"
            tool(
                "consumer-groups",
                *topic,
                "--group",
                control_group,
                "--reset-offsets",
                "--to-earliest",
                "--execute",
            )
            groups = tool("consumer-groups", *bootstrap, "--list").splitlines()
            if control_group not in groups:
                raise RuntimeError("Independent offset control missing.")
            if GROUP in groups:
                raise RuntimeError("The supposedly read-only group persisted after shutdown.")
            print(
                json.dumps(
                    {
                        "kafka": "4.4.0",
                        "sha512": SHA512,
                        "seeded": 1,
                        "acknowledged": sent,
                        "live": received,
                        "independentReplay": len(expected),
                        "groupPersisted": False,
                        "controlGroupPersisted": True,
                    }
                )
            )
        finally:
            broker.terminate()
            try:
                broker.wait(timeout=20)
            except subprocess.TimeoutExpired:
                broker.kill()
                broker.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", required=True, type=Path, help="kafka_2.13-4.4.0.tgz")
    parser.add_argument("--java-home", required=True, type=Path, help="Local JDK 17+ home")
    args = parser.parse_args()
    if not (ROOT / "Package.swift").is_file():
        parser.error("Run this optional verification from a Rill source checkout.")
    with tempfile.TemporaryDirectory(prefix="rill-kafka-") as temporary:
        run(Path(temporary), args.archive, args.java_home)


if __name__ == "__main__":
    main()
