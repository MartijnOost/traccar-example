#!/usr/bin/env python3
"""The page where a visitor chooses their own password: /welcome on this server, behind Caddy.

The mail service of transformaitive.com mails a visitor a link with a code. This page asks that service whose code it is,
makes the account with that mail address, and tells the service that the link has been used. No password is kept or logged
here; the software itself keeps it, as it does for every login. An account can only look, and lasts 30 days.

The same file is in traccar-example and lender-example. What differs is in the file it reads: fleet.py or lender.py, each
with  visitor_account(mail, password, until)  and  visitor_tidy(known, now).
"""
import hashlib, http.server, importlib, json, os, re, sys, threading, time, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
SANDBOX = os.environ["SANDBOX"]                       # deliveries or loans, as the mail service calls it
SOFTWARE = importlib.import_module(os.environ["SOFTWARE"])  # fleet or lender
MAIL_SERVICE = os.environ.get("MAIL_SERVICE") or "https://transformaitive.com/s"
STATE = os.environ.get("STATE", "/state/visitors.json")
PORT = int(os.environ.get("PORT", "8099"))
DAYS = 30
SIGN_IN = "/fineract-provider/api/v1/authentication"  # at the lender only
CODE = re.compile(r"[A-Za-z0-9]{24}")
MAIL = re.compile(r"[A-Za-z0-9._%+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}")
one_at_a_time = threading.Lock()
asked = []  # when the mail service was asked something, the last minute


def state(change=None):
    """{"used": {fingerprint of a code: when}, "until": {number of an account: when it ends}}. No address and no password."""
    try:
        with open(STATE) as f:
            now = json.load(f)
    except FileNotFoundError:
        now = {"used": {}, "until": {}}
    if change:
        change(now)
        with open(STATE + ".new", "w") as f:
            json.dump(now, f)
        os.replace(STATE + ".new", STATE)
    return now


def service(what, code):
    """What the mail service says about a link: {"mail": ...}, or None when it is not a link that still works."""
    asked[:] = [t for t in asked if t > time.time() - 60] + [time.time()]
    if len(asked) > 60:
        raise RuntimeError("too many questions in one minute")
    ask = urllib.request.Request(f"{MAIL_SERVICE}/sandbox/{what}", json.dumps({"code": code, "sandbox": SANDBOX}).encode(), {"content-type": "application/json", "user-agent": "sandbox"})
    try:
        with urllib.request.urlopen(ask, timeout=12) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        if e.code == 410:
            return None
        raise


def whose(code):
    if not isinstance(code, str) or not CODE.fullmatch(code):
        return None
    if hashlib.sha256(code.encode()).hexdigest() in state()["used"]:
        return None
    said = service("whose", code)
    mail = said and said.get("mail")
    return mail if isinstance(mail, str) and MAIL.fullmatch(mail) and len(mail) <= 100 else None


def refused(password, mail):
    if not isinstance(password, str) or len(password) < 10:
        return "Choose at least 10 characters."
    if len(password) > 50:
        return "Choose at most 50 characters."
    if not re.fullmatch(r"[!-~]+", password):
        return "Use only letters without accents, digits and signs, and no spaces."
    if password.lower() in (mail.lower(), mail.split("@")[0].lower()) or len(set(password)) < 5:
        return "That password is too easy to guess."


def choose(code, password):
    with one_at_a_time:
        mail = whose(code)
        if not mail:
            return 410, {"why": "link"}
        why = refused(password, mail)
        if why:
            return 422, {"why": why}
        until = int(time.time()) + DAYS * 86400
        try:
            number = SOFTWARE.visitor_account(mail, password, until)
        except SOFTWARE.NotAllowed as e:
            return 422, {"why": str(e)}
        def done(s):
            s["used"][hashlib.sha256(code.encode()).hexdigest()] = int(time.time())
            s["until"][str(number)] = until
        state(done)
        try:
            service("used", code)
        except Exception as e:  # it is used here all the same; the service forgets the link after a day
            print("the mail service was not told:", type(e).__name__, flush=True)
        return 200, {"mail": mail}


def tidy_for_ever():
    while True:
        try:
            with one_at_a_time:
                def old(s):
                    s["until"] = {str(k): v for k, v in SOFTWARE.visitor_tidy({k: v for k, v in s["until"].items()}, int(time.time()), DAYS).items()}
                    s["used"] = {k: v for k, v in s["used"].items() if v > time.time() - 3 * 86400}
                state(old)
        except (Exception, SystemExit) as e:
            print("tidying did not work:", type(e).__name__, flush=True)
        time.sleep(int(os.environ.get("TIDY_EVERY", "600")))


class Page(http.server.BaseHTTPRequestHandler):
    timeout = 20
    server_version, sys_version = "door", ""

    def answer(self, status, body, kind="application/json"):
        body = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        for k, v in (("Content-Type", kind), ("Content-Length", str(len(body))), ("Cache-Control", "no-store"), ("Referrer-Policy", "no-referrer"), ("X-Frame-Options", "DENY"),
                     ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'")):
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.split("?")[0] != "/welcome":
            return self.answer(404, {})
        with open(os.path.join(HERE, "welcome.html"), "rb") as f:
            self.answer(200, f.read(), "text/html; charset=utf-8")

    def do_POST(self):
        try:
            size = int(self.headers.get("content-length") or 0)
            if not 0 < size <= 2000 or not (self.headers.get("content-type") or "").startswith("application/json"):
                return self.answer(400, {})
            said = json.loads(self.rfile.read(size))
            if not isinstance(said, dict):
                return self.answer(400, {})
            if self.path == SIGN_IN and hasattr(SOFTWARE, "visitor_sign_in"):
                return self.sign_in(SOFTWARE.visitor_sign_in(said))
            if self.path == "/welcome/link":
                mail = whose(said.get("code"))
                return self.answer(200, {"mail": mail}) if mail else self.answer(410, {"why": "link"})
            if self.path == "/welcome/password":
                return self.answer(*choose(said.get("code"), said.get("password")))
            self.answer(404, {})
        except ValueError:
            self.answer(400, {})
        except (Exception, SystemExit) as e:  # only the kind of trouble: its text could hold an address
            print("trouble:", type(e).__name__, flush=True)
            self.answer(502, {})

    def sign_in(self, asked):
        """Hands a sign-in on to the software, with the account's name in the place of the mail address."""
        tenant = self.headers.get("Fineract-Platform-TenantId") or "default"
        ask = urllib.request.Request(SOFTWARE.API + "/authentication", json.dumps(asked).encode(), {"content-type": "application/json", "Fineract-Platform-TenantId": tenant})
        try:
            with SOFTWARE.opener.open(ask, timeout=30) as r:
                self.answer(r.status, r.read())
        except urllib.error.HTTPError as e:
            self.answer(e.code, e.read())

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    threading.Thread(target=tidy_for_ever, daemon=True).start()
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Page).serve_forever()
