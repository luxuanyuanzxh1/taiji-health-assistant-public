"""Project-local simulator relay. No credentials or text are logged or persisted."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import fcntl
from contextlib import contextmanager
import json
import os
from pathlib import Path
import sys
import threading
import urllib.error
import urllib.request

ENDPOINT = 'https://api.minimax.cn/v1/t2a_v2'


class RelayError(Exception):
    pass


class Budget:
    def __init__(self, path):
        self.path = Path(path)
        self.lock = threading.Lock()
        self.reserved = self._read()['reserved_units']

    def _read(self):
        try:
            state = json.loads(self.path.read_text()) if self.path.exists() else {'reserved_units': 0, 'owner': 'local'}
            value = state['reserved_units']
            if type(value) is not int or not 0 <= value <= 2800 or state.get('owner', 'local') not in ('local', 'cloud'):
                raise ValueError()
            if state.get('owner') == 'cloud':
                if not isinstance(state.get('cloud_destination'), str) or type(state.get('cloud_cap_nano')) is not int or not 0 <= state['cloud_cap_nano'] <= 900000000:
                    raise ValueError()
            return state
        except (ValueError, KeyError, OSError, TypeError):
            raise RelayError('预算记录不可用，尚未发起调用') from None

    @contextmanager
    def _transaction(self):
        with self.lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            with self.path.with_suffix('.lock').open('a+b') as guard:
                fcntl.flock(guard, fcntl.LOCK_EX)
                try:
                    yield self._read()
                finally:
                    fcntl.flock(guard, fcntl.LOCK_UN)

    def _write(self, state):
        temporary = self.path.with_suffix('.tmp')
        temporary.write_text(json.dumps(state))
        os.replace(temporary, self.path)
        self.reserved = state['reserved_units']

    def require_local(self):
        with self._transaction() as state:
            if state.get('owner') == 'cloud':
                raise RelayError('试听预算已迁移至手机云服务，本机中转不再计费；请使用系统朗读或重试云端连接')

    def reserve(self, units):
        with self._transaction() as state:
            if state.get('owner') == 'cloud':
                raise RelayError('试听预算已迁移至手机云服务，本机中转不再计费')
            total = state['reserved_units'] + units
            if total > 2800:
                raise RelayError('本轮试听预算已到上限，请切回系统朗读')
            self._write({**state, 'reserved_units': total})

    def transfer_to_cloud(self, destination):
        with self._transaction() as state:
            if state.get('owner') == 'cloud':
                if state['cloud_destination'] != destination:
                    raise RelayError('这笔试听预算已分配给另一个云服务，不能重复分配')
                return state['cloud_cap_nano']
            cap = min(900000000, 980000000-state['reserved_units']*350000)
            self._write({**state, 'owner': 'cloud', 'cloud_destination': destination, 'cloud_cap_nano': cap})
            return cap

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Relay:
    def __init__(self, key, budget, transport=None):
        self.key = key
        self.budget = budget
        self.transport = transport or self._upstream

    def synthesize(self, body):
        text = body.get('text') if isinstance(body, dict) else None
        if not isinstance(text, str) or not text.strip() or len(text) > 500:
            raise RelayError('请输入1至500字的朗读内容')
        payload = {
            'model': 'speech-2.8-hd', 'text': text, 'stream': False,
            'voice_setting': {'voice_id': 'Chinese (Mandarin)_Gentle_Senior', 'speed': 0.88, 'vol': 1, 'pitch': 0},
            'audio_setting': {'format': 'mp3', 'sample_rate': 32000, 'bitrate': 128000, 'channel': 1},
            'language_boost': 'Chinese', 'output_format': 'hex',
        }
        # Reserve two billable characters per Unicode code point, including
        # punctuation. Failed/cancelled requests keep their reservation.
        self.budget.reserve(len(text) * 2)
        result = self.transport(payload)
        base = result.get('base_resp') if isinstance(result, dict) else None
        status = base.get('status_code') if isinstance(base, dict) else None
        if status != 0:
            if status == 1004:
                raise RelayError('MiniMax密钥未通过验证，请在Mac重新输入')
            if status == 1008:
                raise RelayError('MiniMax余额或额度不足，未自动充值')
            raise RelayError('MiniMax暂未完成语音生成，请切回系统朗读')
        try:
            audio = bytes.fromhex(result['data']['audio'])
            if not audio or len(audio) > 8_000_000:
                raise ValueError()
            return audio
        except (ValueError, KeyError, TypeError):
            raise RelayError('MiniMax未返回有效音频') from None

    def _upstream(self, payload):
        request = urllib.request.Request(ENDPOINT, json.dumps(payload).encode(), {
            'Authorization': 'Bearer ' + self.key, 'Content-Type': 'application/json',
        })
        try:
            with urllib.request.build_opener(NoRedirect()).open(request, timeout=30) as response:
                data = response.read(16_000_001)
                if len(data) > 16_000_000:
                    raise RelayError('语音响应过大，请缩短内容')
                return json.loads(data)
        except urllib.error.HTTPError as error:
            if error.code in (401, 403):
                raise RelayError('MiniMax密钥未通过验证，请在Mac重新输入') from None
            if error.code == 429:
                raise RelayError('MiniMax请求过于频繁，未自动重试') from None
            raise RelayError('MiniMax服务暂不可用，未自动重试') from None
        except (urllib.error.URLError, TimeoutError, ValueError, OSError):
            raise RelayError('无法连接MiniMax，请检查Mac网络后重试') from None


def make_server(relay, port=8766):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def send_body(self, status, body, content_type):
            try:
                self.send_response(status)
                self.send_header('Content-Type', content_type)
                self.send_header('Content-Length', str(len(body)))
                self.send_header('Cache-Control', 'no-store')
                self.end_headers()
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def do_GET(self):
            if self.path != '/health':
                self.send_body(404, b'{}', 'application/json')
                return
            self.send_body(200, json.dumps({'status': 'ready', 'reserved_units': relay.budget.reserved}).encode(), 'application/json')

        def do_POST(self):
            if self.headers.get('Origin'):
                self.send_body(403, b'{}', 'application/json')
                return
            if self.path != '/v1/tts':
                self.send_body(404, b'{}', 'application/json')
                return
            try:
                length = int(self.headers.get('Content-Length', '0'))
                if not 0 < length <= 8000 or self.headers.get_content_type() != 'application/json':
                    raise RelayError('朗读请求格式无效')
                body = json.loads(self.rfile.read(length))
                audio = relay.synthesize(body)
                self.send_body(200, audio, 'audio/mpeg')
            except (ValueError, UnicodeError, RelayError, OSError) as error:
                message = str(error) if isinstance(error, RelayError) else '本机语音请求未完成'
                self.send_body(400, json.dumps({'message': message}, ensure_ascii=False).encode(), 'application/json')
    return ThreadingHTTPServer(('127.0.0.1', port), Handler)


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--transfer-budget':
        try:
            print(Budget(Path(__file__).parent / 'state/budget.json').transfer_to_cloud(sys.argv[2]))
        except RelayError as error:
            print(str(error), file=sys.stderr)
            raise SystemExit(1) from None
        raise SystemExit(0)
    # The AppKit launcher supplies the credential through an anonymous pipe.
    key = sys.stdin.readline().strip()
    if not key:
        raise SystemExit('未输入密钥，未启动语音中转')
    try:
        budget = Budget(Path(__file__).parent / 'state/budget.json')
        budget.require_local()
        relay = Relay(key, budget)
        server = make_server(relay)
    except (RelayError, OSError):
        raise SystemExit('语音中转未启动：请检查预算记录或本机端口占用') from None
    print('本机语音中转已启动，仅接受本机请求，累计试听上限0.98元。', flush=True)
    server.serve_forever()
