import unittest

import httpx

from wisland.core.http import create_client


class ProxyFallbackTests(unittest.TestCase):
    def test_valid_environment_keeps_original_options(self):
        expected = object()
        calls = []

        def factory(*args, **kwargs):
            calls.append(kwargs)
            return expected

        self.assertIs(create_client(factory, timeout=3), expected)
        self.assertEqual(calls, [{"timeout": 3}])

    def test_invalid_environment_proxy_retries_without_trust_env(self):
        expected = object()
        calls = []

        def factory(*args, **kwargs):
            calls.append(kwargs)
            if kwargs.get("trust_env", True):
                raise httpx.InvalidURL("invalid proxy")
            return expected

        self.assertIs(create_client(factory, timeout=3), expected)
        self.assertEqual(calls, [{"timeout": 3}, {"timeout": 3, "trust_env": False}])

    def test_explicit_direct_mode_is_not_retried(self):
        calls = []

        def factory(*args, **kwargs):
            calls.append(kwargs)
            raise httpx.InvalidURL("invalid explicit proxy")

        with self.assertRaises(httpx.InvalidURL):
            create_client(factory, trust_env=False)
        self.assertEqual(calls, [{"trust_env": False}])


if __name__ == "__main__":
    unittest.main()