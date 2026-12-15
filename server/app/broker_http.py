import logging
from contextlib import contextmanager
from threading import local

_request_logging = local()


class _BrokerRequestLogFilter(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        # urllib3 includes the full query string in debug request logs.
        return not getattr(_request_logging, "private", False)


logging.getLogger("urllib3.connectionpool").addFilter(_BrokerRequestLogFilter())


@contextmanager
def private_broker_request():
    previous = getattr(_request_logging, "private", False)
    _request_logging.private = True
    try:
        yield
    finally:
        _request_logging.private = previous
