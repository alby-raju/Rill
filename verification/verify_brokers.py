#!/usr/bin/env python3
"""Exercise native clients against fresh loopback Mosquitto and RabbitMQ instances."""

import argparse
import json
import os
import socket
import subprocess
import tempfile
import time
from contextlib import ExitStack, contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def ports(count):
    with ExitStack() as stack:
        allocated = [stack.enter_context(socket.socket()) for _ in range(count)]
        for sock in allocated:
            sock.bind(("127.0.0.1", 0))
        return [sock.getsockname()[1] for sock in allocated]


@contextmanager
def service(command, port, root, env):
    with (
        tempfile.TemporaryFile() as log,
        subprocess.Popen(
            command, cwd=root, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=log
        ) as process,
    ):
        try:
            for _ in range(300):
                if process.poll() is not None:
                    break
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                        pass
                except OSError:
                    time.sleep(0.1)
                    continue
                yield
                return
            log.seek(0)
            raise RuntimeError(
                f"{command[0]} failed to start. " + log.read().decode(errors="replace")[-1800:]
            )
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def exercise(args, root):
    mqtt, amqp, epmd, distribution = ports(4)
    env = {"HOME": str(root), "PATH": os.environ["PATH"], "LANG": "en_US.UTF-8"}
    subprocess.run(
        [args.passwd, "-c", "-b", "passwd", "rill", "local-only"],
        cwd=root,
        env=env,
        check=True,
        timeout=10,
    )
    (root / "mosquitto.conf").write_text(
        f"listener {mqtt} 127.0.0.1\nallow_anonymous false\npassword_file {root}/passwd\npersistence false\n"
    )
    # Keep the Erlang VM, node discovery, broker and CLI distribution ports private.
    env.update(
        ERL_EPMD_ADDRESS="127.0.0.1",
        ERL_EPMD_PORT=str(epmd),
        ERL_FLAGS="+S 2 -start_epmd false -kernel inet_dist_use_interface {127,0,0,1}",
        RABBITMQ_NODENAME=f"rill{amqp}@localhost",
        RABBITMQ_DIST_PORT=str(distribution),
        RABBITMQ_BASE=str(root),
        RABBITMQ_MNESIA_BASE=str(root / "db"),
        RABBITMQ_LOG_BASE=str(root / "logs"),
        RABBITMQ_CONFIG_FILE=str(root / "rabbitmq.conf"),
        RABBITMQ_PLUGINS_EXPAND_DIR=str(root / "plugins"),
        RABBITMQ_ENABLED_PLUGINS_FILE=str(root / "enabled_plugins"),
        RABBITMQ_CONF_ENV_FILE=str(root / "rabbitmq-env.conf"),
        RABBITMQ_ALLOW_INPUT="1",
        RABBITMQ_SERVER_ADDITIONAL_ERL_ARGS="-noinput",
    )
    (root / "rabbitmq.conf").write_text(
        f"listeners.tcp.1 = 127.0.0.1:{amqp}\ndistribution.listener.interface = 127.0.0.1\n"
    )
    (root / "queues.json").write_text(
        json.dumps(
            {
                "queues": [
                    {
                        "name": "existing",
                        "vhost": "/",
                        "durable": True,
                        "auto_delete": False,
                        "arguments": {},
                    }
                ]
            }
        )
    )

    def control(*parts):
        return subprocess.check_output(
            [args.rabbit / "rabbitmqctl", "--quiet", *parts],
            env=env,
            cwd=root,
            text=True,
            timeout=45,
        ).strip()

    with ExitStack() as stack:
        stack.enter_context(service([args.mosquitto, "-c", "mosquitto.conf"], mqtt, root, env))
        stack.enter_context(
            service(["epmd", "-address", "127.0.0.1", "-port", str(epmd)], epmd, root, env)
        )
        stack.enter_context(service([args.rabbit / "rabbitmq-server"], amqp, root, env))
        control("import_definitions", str(root / "queues.json"))

        def verify_queue():
            rows = control("list_queues", "--no-table-headers", "name", "messages", "consumers")
            if rows.split() != ["existing", "0", "0"]:
                raise RuntimeError(
                    "Unexpected topology, pending delivery or open consumer: " + rows
                )

        verify_queue()
        result = subprocess.run(
            [
                "swift",
                "test",
                "--filter",
                "BrokerProtocolTests.test(MQTTBothVersions|AMQPExistingQueue)",
            ],
            env={
                **os.environ,
                "RILL_LOCAL_MQTT_PORT": str(mqtt),
                "RILL_LOCAL_AMQP_PORT": str(amqp),
            },
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            cwd=ROOT,
            timeout=1200,
        )
        print(result.stdout)
        result.check_returncode()
        if "Executed 2 tests, with 0 failures" not in result.stdout:
            raise RuntimeError("Expected two successful broker test cases without skips")
        verify_queue()
        print(
            "PASS real MQTT 3.1.1 and 5, QoS 0/1/2, retained replay and AMQP confirms, login rejection, acknowledged delivery and unchanged queues"
        )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mosquitto", type=Path, required=True)
    parser.add_argument("--passwd", type=Path, required=True, help="mosquitto_passwd executable")
    parser.add_argument(
        "--rabbit", type=Path, required=True, help="Private RabbitMQ distribution sbin directory"
    )
    arguments = parser.parse_args()
    for key, path in vars(arguments).items():
        setattr(arguments, key, path.resolve(strict=True))
    with tempfile.TemporaryDirectory(prefix="rill-brokers-") as directory:
        exercise(arguments, Path(directory))
