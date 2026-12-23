import pytest


def pytest_addoption(parser):
    parser.addoption("--speech", action="store_true", help="also run the tests that download and use the speech model")


def pytest_collection_modifyitems(config, items):
    if not config.getoption("--speech"):
        for item in items:
            if "test_speech" in item.nodeid:
                item.add_marker(pytest.mark.skip(reason="needs --speech"))
