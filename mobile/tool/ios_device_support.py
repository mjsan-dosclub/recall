"""Prevent an update from dropping a device family in the released app."""

def verify_device_support(app_info, baseline):
    if app_info.get('CFBundleIdentifier') != baseline['CFBundleIdentifier']:
        raise ValueError('Archive bundle ID differs from the released compatibility baseline.')
    supported = set(app_info.get('UIDeviceFamily', []))
    missing = set(baseline['UIDeviceFamily']) - supported
    if missing:
        names = {1: 'iPhone', 2: 'iPad'}
        dropped = ', '.join(names.get(value, str(value)) for value in sorted(missing))
        raise ValueError(
            f'Archive drops released {dropped} support from build {baseline["releasedBuild"]}. '
            'Restore Targeted Device Family before uploading (App Store error 90101).')
