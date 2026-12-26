"""Control one delayed response on the disposable HTTP fixture."""

import uuid
from http.client import HTTPConnection
from urllib.parse import urlsplit


class HeldResponse:
    def __init__(self, base):
        self.url = base + "/hold/" + uuid.uuid4().hex

    def control(self, action):
        endpoint = urlsplit(self.url)
        connection = HTTPConnection(endpoint.hostname, endpoint.port, timeout=8)
        try:
            connection.request("GET", endpoint.path + "/" + action)
            response = connection.getresponse()
            assert response.status == 204, f"Fixture {action} failed: {response.status}"
        finally:
            connection.close()
