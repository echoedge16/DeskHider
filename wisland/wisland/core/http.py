from __future__ import annotations

import httpx


def create_client(factory, *args, **kwargs):
    try:
        return factory(*args, **kwargs)
    except httpx.InvalidURL:
        if kwargs.get("trust_env", True) is False:
            raise
        options = dict(kwargs)
        options["trust_env"] = False
        return factory(*args, **options)


def install_proxy_fallback():
    original = httpx.Client
    if getattr(original, "_wisland_proxy_fallback", False):
        return

    def client(*args, **kwargs):
        return create_client(original, *args, **kwargs)

    client._wisland_proxy_fallback = True
    httpx.Client = client