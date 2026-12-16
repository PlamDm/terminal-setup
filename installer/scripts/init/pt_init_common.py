#!/usr/bin/env python3
"""Initialize a ZC repo workspace from the shared manifests repository."""

import pt_init

MANIFEST_URL = "https://git.swf.i.mercedes-benz.com/yangtze/zc/manifests"
VARIANTS = ("p", "r", "f", "d")


def main():
    pt_init.VARIANT_MANIFEST_URLS = {
        variant: MANIFEST_URL for variant in VARIANTS
    }
    return pt_init.main()


if __name__ == "__main__":
    raise SystemExit(main())
