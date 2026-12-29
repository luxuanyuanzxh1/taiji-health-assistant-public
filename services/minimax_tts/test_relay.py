import concurrent.futures
import json
from pathlib import Path
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

from relay import Budget, Relay, RelayError, make_server


class RelayTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name) / 'budget.json'

    def test_domestic_voice_and_successful_audio(self):
        requests = []
        def upstream(payload):
            requests.append(payload)
            return {'base_resp': {'status_code': 0}, 'data': {'audio': '494433'}}
        relay = Relay('synthetic-test-only', Budget(self.path), upstream)
        self.assertEqual(relay.synthesize({'text': '慢慢呼吸。'}), b'ID3')
        self.assertEqual(requests[0]['model'], 'speech-2.8-hd')
        self.assertEqual(requests[0]['voice_setting']['voice_id'], 'Chinese (Mandarin)_Gentle_Senior')
        self.assertEqual(requests[0]['voice_setting']['speed'], 0.88)
        self.assertEqual(requests[0]['output_format'], 'hex')
        self.assertNotIn('synthetic-test-only', json.dumps(requests))

    def test_budget_survives_restart_and_failed_requests_stay_reserved(self):
        def upstream(_):
            return {'base_resp': {'status_code': 1008, 'status_msg': 'private upstream diagnostic'}}
        relay = Relay('synthetic-test-only', Budget(self.path), upstream)
        for _ in range(2):
            with self.assertRaisesRegex(RelayError, '余额或额度'):
                relay.synthesize({'text': '慢' * 500})
        restarted = Budget(self.path)
        self.assertEqual(restarted.reserved, 2000)
        with self.assertRaisesRegex(RelayError, '试听预算'):
            restarted.reserve(1000)
        self.assertEqual(restarted.reserved, 2000)

    def test_concurrent_reservations_cannot_exceed_cap(self):
        budget = Budget(self.path)
        def attempt(_):
            try:
                budget.reserve(500)
                return True
            except RelayError:
                return False
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            result = list(pool.map(attempt, range(8)))
        self.assertEqual(sum(result), 5)
        self.assertEqual(Budget(self.path).reserved, 2500)

    def test_malformed_provider_response_returns_safe_error(self):
        for response in [None, [], {'base_resp': None}, {'base_resp': []}]:
            relay = Relay('synthetic-test-only', Budget(self.path), lambda _, value=response: value)
            with self.assertRaisesRegex(RelayError, '暂未完成'):
                relay.synthesize({'text': '非私人短句'})

    def test_invalid_text_and_audio_fail_without_leaking_response(self):
        relay = Relay('synthetic-test-only', Budget(self.path), lambda _: {'base_resp': {'status_code': 0}, 'data': {'audio': 'not hex'}})
        for text in ['', 'a' * 501, None]:
            with self.assertRaises(RelayError):
                relay.synthesize({'text': text})
        self.assertEqual(relay.budget.reserved, 0)
        with self.assertRaisesRegex(RelayError, '音频'):
            relay.synthesize({'text': '非私人短句'})
        self.path.write_text('invalid state')
        with self.assertRaisesRegex(RelayError, '预算记录'):
            Budget(self.path)

    def test_real_http_contract_and_browser_origin_rejected(self):
        relay = Relay('synthetic-test-only', Budget(self.path), lambda _: {'base_resp': {'status_code': 0}, 'data': {'audio': '494433'}})
        server = make_server(relay, port=0)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        url = f'http://127.0.0.1:{server.server_port}/v1/tts'
        data = json.dumps({'text': '慢慢呼吸。'}).encode()
        request = urllib.request.Request(url, data, {'Content-Type': 'application/json'})
        local = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        with local.open(request) as response:
            self.assertEqual(response.headers['Content-Type'], 'audio/mpeg')
            self.assertEqual(response.read(), b'ID3')
        request.add_header('Origin', 'https://untrusted.example')
        with self.assertRaises(urllib.error.HTTPError) as error:
            local.open(request)
        self.assertEqual(error.exception.code, 403)
        self.assertEqual(relay.budget.reserved, 10)


if __name__ == '__main__':
    unittest.main()
