"""Check the notices users receive against the source revision being packaged."""


def _check_directory(directory):
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError(f"Expected a regular directory: {directory}")


def _check_notices(root, directory):
    _check_directory(directory)
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
        source = root / name
        packaged = directory / name
        for path in (source, packaged):
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"Expected a regular notice file: {path}")
        if (
            packaged.stat().st_size != source.stat().st_size
            or packaged.read_bytes() != source.read_bytes()
        ):
            raise ValueError(f"Packaged notice differs from source: {packaged}")


def _check_resources(root, resources):
    _check_notices(root, resources)
    # SwiftPM also ships a fallback copy used by source builds. Check both layouts.
    bundle = resources / "Rill_Rill.bundle"
    if bundle.exists() or bundle.is_symlink():
        _check_directory(bundle)
        contents = bundle / "Contents"
        if contents.exists() or contents.is_symlink():
            _check_directory(contents)
            _check_notices(root, contents / "Resources")
        else:
            _check_notices(root, bundle)


def verify_app_notices(root, app):
    _check_directory(app)
    _check_directory(app / "Contents")
    _check_resources(root, app / "Contents/Resources")


def verify_cli_notices(root, installation):
    _check_notices(root, installation)
    _check_resources(root, installation / "Resources")
