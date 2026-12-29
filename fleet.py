#!/usr/bin/env python3
"""Fills an empty Traccar with a made-up company, and drives its vehicles.

  fleet.py setup   makes the logins, vehicles, drivers, orders, zones and three days of history. Runs once: when the
                   company is there already it changes nothing.
  fleet.py ready   says with its result whether the company is complete.
  fleet.py drive   sends one position per vehicle, for this minute. A timer runs it every minute.
  fleet.py visitor   makes the login for visitors, who may only look, and prints the number of the visitors' mark: the
                     calendar only they have, by which the Caddyfile knows them. What is right already stays.
  fleet.py renew     takes the visitors' login away, with everybody who is signed in with it. "visitor" then makes a new one.
  fleet.py check WEB  tries on https://WEB that a visitor can look and can change nothing.
  fleet.py lock-visitor KEY  shows the visitors' login, locked for the mail service with the public key in the file KEY.
  fleet.py lock KEY  shows the logins Harbour's explorer uses, locked with the public key in the file KEY.

Everything is invented: the company, the people, the vehicles and the trips. Only the software is real.
The passwords are made on this machine and written to a file only its owner can read. They are never printed.
"""
import base64, calendar, json, math, os, secrets, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

API = os.environ.get("TRACCAR_API", "http://127.0.0.1:8082/api")
FEED = os.environ.get("TRACCAR_FEED", "http://127.0.0.1:5055/")
KEYS = os.environ.get("TRACCAR_KEYS", "/etc/traccar-example/logins.json")
COMPANY = "Example Couriers (made-up)"

# Rough lines along main roads: [latitude, longitude]
GHENT, ANTWERP, BRUSSELS, BRUGES, MECHELEN = [51.054, 3.725], [51.219, 4.402], [50.850, 4.352], [51.209, 3.225], [51.026, 4.478]
VEHICLES = [
    # name, number, kind, group, stops, first hour of work
    ("Van 1", "EX-VAN-001", "van", "City deliveries", [GHENT, [51.10, 3.99], [51.165, 4.14], ANTWERP, [51.165, 4.14], GHENT], 7),
    ("Van 2", "EX-VAN-002", "van", "City deliveries", [ANTWERP, [51.13, 4.44], MECHELEN, [50.93, 4.43], BRUSSELS, MECHELEN, ANTWERP], 8),
    ("Van 3 (cooled)", "EX-VAN-003", "van", "City deliveries", [BRUGES, [51.13, 3.44], GHENT, [51.13, 3.44], BRUGES], 6),
    ("Truck 1", "EX-TRUCK-001", "truck", "Long distance", [ANTWERP, [51.165, 4.14], [51.10, 3.99], GHENT, [51.13, 3.44], BRUGES, GHENT, ANTWERP], 5),
    ("Truck 2 (cooled)", "EX-TRUCK-002", "truck", "Long distance", [BRUSSELS, [50.94, 4.04], GHENT, [51.13, 3.44], BRUGES, GHENT, BRUSSELS], 6),
    ("Pool car", "EX-CAR-001", "car", None, [GHENT, [50.94, 4.04], BRUSSELS, [50.94, 4.04], GHENT], 9),
]
LOGINS = {  # who, may they change things
    "owner": ("Owner (made-up)", {}),
    "planner": ("Planner (made-up)", {"deviceLimit": -1, "userLimit": 0}),
    "driver": ("Driver of Van 1 (made-up)", {"readonly": False, "deviceReadonly": True}),
    "customer": ("Customer who follows Truck 1 (made-up)", {"readonly": True}),
}
# For people who want to look around: one login that many share, and an account of their own for who asks (door.py). What
# Traccar still lets a look-only login do (change its own password, share a vehicle with the whole internet) is stopped in
# the Caddyfile, for every login that has the calendar MARK.
VISITOR = {"name": "Visitor, may only look (made-up)", "readonly": True, "deviceReadonly": True, "limitCommands": True,
           "fixedEmail": True, "disableReports": False, "administrator": False, "disabled": False, "deviceLimit": 0, "userLimit": 0}
MARK = "Visitors, who may only look (made-up)"


def call(method, path, body=None, login=None, form=False):
    data = None if body is None else (urllib.parse.urlencode(body) if form else json.dumps(body)).encode()
    headers = {"content-type": "application/x-www-form-urlencoded" if form else "application/json", "accept": "application/json"}
    if login:
        headers["authorization"] = "Basic " + base64.b64encode(f"{login['email']}:{login['password']}".encode()).decode()
    with urllib.request.urlopen(urllib.request.Request(API + path, data, headers, method=method), timeout=30) as r:
        text = r.read().decode()
        return json.loads(text) if text[:1] in ("[", "{") else text


def place(vehicle, seconds):
    """Where a vehicle is at this second of the day: driving its line at 55 to 80 km/h, 25 minutes at each big stop."""
    _, number, kind, _, line, start = vehicle
    t = seconds - start * 3600
    speed = 62 if kind == "truck" else 74 if kind == "car" else 68
    if t < 0:
        return line[0], 0
    for a, b in zip(line, line[1:]):
        km = math.dist([a[0] * 111, a[1] * 70], [b[0] * 111, b[1] * 70])
        drive = km / speed * 3600
        if t < drive:
            f = t / drive
            return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f], speed
        t -= drive
        if b in (GHENT, ANTWERP, BRUSSELS, BRUGES, MECHELEN):
            if t < 1500:
                return b, 0
            t -= 1500
    return line[-1], 0


def send(vehicle, at):
    now = time.gmtime(at)
    seconds = now.tm_hour * 3600 + now.tm_min * 60 + now.tm_sec
    (lat, lon), speed = place(vehicle, seconds) if now.tm_wday < 6 else (vehicle[4][0], 0)
    q = {"id": vehicle[1], "timestamp": int(at), "lat": round(lat, 6), "lon": round(lon, 6), "speed": round(speed / 1.852, 1), "ignition": "true" if speed else "false", "batt": 95}
    if "cooled" in vehicle[0]:
        q["temp1"] = 4 if int(at) // 86400 % 3 else 9  # one day in three the load is too warm
    urllib.request.urlopen(FEED + "?" + urllib.parse.urlencode(q), data=b"", timeout=20).read()


def setup():
    server = call("GET", "/server")
    if not server.get("newServer"):
        if not os.path.exists(KEYS):
            sys.exit("This Traccar has users already, but the file with its logins is gone. Nothing was changed.")
        logins = json.load(open(KEYS))
    else:
        logins = {who: {"email": f"{who}@example.com", "password": secrets.token_urlsafe(15)} for who in LOGINS}
        keep(logins)
        call("POST", "/users", {"name": LOGINS["owner"][0], **logins["owner"]})
    owner = logins["owner"]
    me = lambda method, path, body=None: call(method, path, body, owner)
    # What anyone sees, before and after signing in, says that this is an example.
    server = me("GET", "/server")
    marked = {**server, "registration": False, "latitude": 51.0, "longitude": 4.0, "zoom": 8,
              "announcement": "Example only: a made-up company with made-up vehicles, on real software (Traccar).",
              "attributes": {**server["attributes"], "title": COMPANY, "description": "An example: a made-up company on real software (Traccar)."}}
    if marked != server:
        me("PUT", "/server", marked)
    if server["attributes"].get("exampleReady"):
        return print("The made-up company is there already. Nothing was changed.")
    # An earlier try stopped halfway: take away what it made and start again. The finished mark is set at the very end.
    for kind in ("devices", "groups", "drivers", "geofences", "orders", "maintenance"):
        for x in me("GET", f"/{kind}?all=true"):
            me("DELETE", f"/{kind}/{x['id']}")
    have = {u["email"]: u for u in me("GET", "/users")}
    users = {who: have.get(logins[who]["email"]) or me("POST", "/users", {"name": name, **logins[who], **rights}) for who, (name, rights) in LOGINS.items()}
    link = lambda **pair: me("POST", "/permissions", pair)
    company = me("POST", "/groups", {"name": COMPANY})
    groups = {name: me("POST", "/groups", {"name": name, "groupId": company["id"]}) for name in ("City deliveries", "Long distance")}
    devices = {}
    for name, number, kind, group, _, _ in VEHICLES:
        devices[name] = me("POST", "/devices", {"name": name, "uniqueId": number, "category": kind, "model": "made-up", "groupId": groups[group]["id"] if group else company["id"]})
    link(userId=users["planner"]["id"], groupId=company["id"])
    link(userId=users["driver"]["id"], deviceId=devices["Van 1"]["id"])
    link(userId=users["customer"]["id"], deviceId=devices["Truck 1"]["id"])
    for n, (name, vehicle) in enumerate([("Driver A (made-up)", "Van 1"), ("Driver B (made-up)", "Van 2"), ("Driver C (made-up)", "Truck 1")], 1):
        driver = me("POST", "/drivers", {"name": name, "uniqueId": f"EX-DRIVER-{n}"})
        link(deviceId=devices[vehicle]["id"], driverId=driver["id"])
        link(userId=users["planner"]["id"], driverId=driver["id"])
    for name, (lat, lon) in (("Depot Ghent (made-up)", GHENT), ("Customer site Antwerp (made-up)", ANTWERP)):
        zone = me("POST", "/geofences", {"name": name, "area": f"CIRCLE ({lat} {lon}, 1500)"})
        link(userId=users["planner"]["id"], geofenceId=zone["id"])
        for d in devices.values():
            link(deviceId=d["id"], geofenceId=zone["id"])
    for n, (what, a, b) in enumerate([("Six crates of glassware, fragile", "Depot Ghent", "Shop in Antwerp"), ("Cooled food, keep below 5 degrees", "Depot Bruges", "Kitchen in Ghent"), ("Office chairs, call before arrival", "Depot Antwerp", "Office in Brussels")], 1):
        order = me("POST", "/orders", {"uniqueId": f"EX-ORDER-{n}", "description": what, "fromAddress": a, "toAddress": b})
        link(userId=users["planner"]["id"], orderId=order["id"])
    service = me("POST", "/maintenance", {"name": "Service every 30,000 km", "type": "totalDistance", "start": 30000000, "period": 30000000})
    link(userId=users["planner"]["id"], maintenanceId=service["id"])
    for d in devices.values():
        link(deviceId=d["id"], maintenanceId=service["id"])
    now = int(time.time()) // 60 * 60
    for vehicle in VEHICLES:
        for at in range(now - 3 * 86400, now, 180):
            hour = time.gmtime(at).tm_hour
            if 5 <= hour < 19:
                send(vehicle, at)
        send(vehicle, now)
    # Traccar works through the positions after it has taken them in. Wait until it is done, so the reports are right.
    for _ in range(1200):
        done = [p for p in me("GET", "/positions") if p["attributes"].get("motion") is not None and p["fixTime"][:16] >= time.strftime("%Y-%m-%dT%H:%M", time.gmtime(now))]
        if len(done) == len(VEHICLES):
            break
        time.sleep(1)
    else:
        sys.exit("Traccar did not finish the three days of trips in twenty minutes. Run this again.")
    server = me("GET", "/server")
    me("PUT", "/server", {**server, "attributes": {**server["attributes"], "exampleReady": True}})
    print(f"Made: {len(users)} logins, {len(devices)} vehicles, 3 drivers, 2 zones, 3 orders and three days of trips.")


def keep(logins):
    os.makedirs(os.path.dirname(KEYS), mode=0o700, exist_ok=True)
    with os.fdopen(os.open(KEYS + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(logins, f, indent=1)
    os.replace(KEYS + ".new", KEYS)


def visitor():
    """The login for visitors sees the whole made-up company. Run again, it puts back what is missing and nothing else."""
    logins = json.load(open(KEYS))
    me = lambda method, path, body=None: call(method, path, body, logins["owner"])
    if "visitor" not in logins:
        logins["visitor"] = {"email": "visitor@example.com", "password": secrets.token_urlsafe(12)}
        keep(logins)
    login = logins["visitor"]
    user = next((u for u in me("GET", "/users") if u["email"] == login["email"]), None)
    if not user:
        user = me("POST", "/users", {**VISITOR, **login})
    elif {k: user.get(k) for k in VISITOR} != VISITOR:
        user = me("PUT", f"/users/{user['id']}", {**user, **VISITOR})
    try:
        call("GET", "/devices", login=login)
    except urllib.error.HTTPError as e:
        if e.code != 401:
            raise
        me("PUT", f"/users/{user['id']}", {**user, "password": login["password"]})
    print(give_sight(me, user["id"]))


def give_sight(me, number):
    """This login gets the visitors' mark first, and then sees the whole made-up company. Gives back the number of the mark."""
    mark = next((c for c in me("GET", "/calendars?all=true") if c["name"] == MARK), None)
    if not mark:
        day = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Example//EN\r\nBEGIN:VEVENT\r\nUID:mark@example.com\r\nDTSTAMP:20200101T000000Z\r\nDTSTART:20200101T000000Z\r\nDTEND:20200101T010000Z\r\nSUMMARY:Mark\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        mark = me("POST", "/calendars", {"name": MARK, "data": base64.b64encode(day.encode()).decode()})
    ours = {"calendars": ("calendarId", lambda x: x["id"] == mark["id"]), "groups": ("groupId", lambda x: x["name"] == COMPANY), "drivers": ("driverId", lambda x: x["uniqueId"].startswith("EX-")),
            "geofences": ("geofenceId", lambda x: x["name"].endswith("(made-up)")), "orders": ("orderId", lambda x: x["uniqueId"].startswith("EX-")),
            "maintenance": ("maintenanceId", lambda x: x["name"] == "Service every 30,000 km")}
    for kind, (key, made) in ours.items():
        has = {x["id"] for x in me("GET", f"/{kind}?userId={number}")}
        for x in me("GET", f"/{kind}?all=true"):
            if made(x) and x["id"] not in has:
                me("POST", "/permissions", {"userId": number, key: x["id"]})
    return mark["id"]


class NotAllowed(Exception):
    """A refusal that the visitor may read."""


def is_visitors(user):
    return bool(user["attributes"].get("sandboxVisitor")) and user["readonly"] and not user["administrator"]


def visitor_account(mail, password, until):
    """An account of a visitor's own, for door.py. A new password means a new account: the old one and its sign-ins end.
    Nobody knows the first password, so nobody can use the account before it has the visitors' mark."""
    owner = json.load(open(KEYS))["owner"]
    me = lambda method, path, body=None: call(method, path, body, owner)
    old = next((u for u in me("GET", "/users") if u["email"].lower() == mail.lower()), None)
    if old and not is_visitors(old) or mail.lower().endswith("@example.com"):
        raise NotAllowed("This address can't be used here.")
    if old:
        me("DELETE", f"/users/{old['id']}")
    ends = time.strftime("%Y-%m-%dT%H:%M:%S.000+00:00", time.gmtime(until))
    user = me("POST", "/users", {**VISITOR, "name": "Visitor", "email": mail, "password": secrets.token_urlsafe(24), "expirationTime": ends, "attributes": {"sandboxVisitor": True}})
    give_sight(me, user["id"])
    me("PUT", f"/users/{user['id']}", {**user, "password": password})
    return user["id"]


def visitor_tidy(known, now, days):
    """Removes the visitors' accounts that have ended. Traccar keeps the end itself, and lets nobody in after it."""
    owner, left = json.load(open(KEYS))["owner"], {}
    for u in call("GET", "/users", login=owner):
        if is_visitors(u):
            end = calendar.timegm(time.strptime(u["expirationTime"][:19], "%Y-%m-%dT%H:%M:%S")) if u.get("expirationTime") else 0
            if end <= now:
                call("DELETE", f"/users/{u['id']}", login=owner)
            else:
                left[u["id"]] = end
    return left


def renew():
    logins = json.load(open(KEYS))
    for u in call("GET", "/users", login=logins["owner"]):
        if u["email"] == "visitor@example.com":
            call("DELETE", f"/users/{u['id']}", login=logins["owner"])
    logins.pop("visitor", None)
    keep(logins)


def check(web):
    """Through the web address, as a visitor comes in. Each try is one that Traccar itself would allow or that would do no harm."""
    login = json.load(open(KEYS))["visitor"]

    def ask(method, path, body=None):
        # The password goes in by the back door (stdin), so it never stands in the list of running programs.
        more = [] if body is None else ["-H", "content-type: " + ("application/json" if isinstance(body, dict) else "application/x-www-form-urlencoded"),
                                        "--data", json.dumps(body) if isinstance(body, dict) else body]
        out = subprocess.run(["curl", "-sS", "-m", "20", "--resolve", f"{web}:443:127.0.0.1", *os.environ.get("CURL_MORE", "").split(), "-K", "-", "-w", "\n%{http_code}", "-X", method, *more, f"https://{web}/api{path}"],
                             input=f'user = "{login["email"]}:{login["password"]}"\n', capture_output=True, text=True).stdout
        text, code = out.rsplit("\n", 1)
        return int(code), text
    code, text = ask("GET", "/devices")
    if code == 0:
        sys.exit("The visitors' login could not be tried yet: the web address does not answer.")
    if code != 200:
        sys.exit(f"The visitors' login cannot look: {code}.")
    seen = json.loads(text)
    number = next(u["id"] for u in call("GET", "/users", login=json.load(open(KEYS))["owner"]) if u["email"] == login["email"])
    me = json.loads(ask("GET", f"/users/{number}")[1])
    tries = {"change its own login": ("PUT", f"/users/{number}", me), "share a vehicle": ("POST", "/share/device", f"deviceId={seen[0]['id']}"),
             "make a group": ("POST", "/groups", {"name": "Made by a visitor"}), "remove a vehicle": ("DELETE", "/devices/0", None)}
    went = [what for what, t in tries.items() if ask(*t)[0] != 403]
    if went:
        sys.exit(f"CAREFUL: the visitors' login was not stopped when it tried to {' and to '.join(went)}.")
    print(f"The visitors' login sees {len(seen)} vehicles and can change nothing.")


def lock(key, who):
    """One line for each of these logins, locked with somebody's public key: only they can open it."""
    logins = json.loads(open(KEYS).read())
    for name in who:
        text = json.dumps({"name": logins[name]["email"], "password": logins[name]["password"]}).encode()
        locked = subprocess.run(["openssl", "pkeyutl", "-encrypt", "-pubin", "-inkey", key, "-pkeyopt", "rsa_padding_mode:oaep", "-pkeyopt", "rsa_oaep_md:sha256"], input=text, capture_output=True, check=True).stdout
        print(name, base64.b64encode(locked).decode())


if __name__ == "__main__":
    if sys.argv[1:] == ["setup"]:
        setup()
    elif sys.argv[1:] == ["ready"]:
        sys.exit(0 if call("GET", "/server")["attributes"].get("exampleReady") else 1)
    elif sys.argv[1:] == ["drive"]:
        for v in VEHICLES:
            send(v, time.time())
    elif sys.argv[1:] == ["visitor"]:
        visitor()
    elif sys.argv[1:] == ["renew"]:
        renew()
    elif sys.argv[1:2] == ["check"] and len(sys.argv) == 3:
        check(sys.argv[2])
    elif sys.argv[1:2] == ["lock-visitor"] and len(sys.argv) == 3:
        call("GET", "/devices", login=json.load(open(KEYS))["visitor"])  # a login that does not work is not handed over
        lock(sys.argv[2], ("visitor",))
    elif sys.argv[1:2] == ["lock"] and len(sys.argv) == 3:
        lock(sys.argv[2], ("planner", "driver", "customer"))  # never the owner, nor the visitors
    else:
        sys.exit(__doc__)
