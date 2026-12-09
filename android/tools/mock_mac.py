#!/usr/bin/env python3
"""Faux serveur Mac pour tester Goalong Android (contrat « Liaison téléphone » v1).

Stdlib seulement. Écoute sur 127.0.0.1 par défaut (jamais 0.0.0.0 sans --host explicite).
Depuis l'émulateur Android, le Mac de test est 10.0.2.2.

    python3 android/tools/mock_mac.py                 # port 47731, code ABCDEFGH, mot de passe test123
    python3 android/tools/mock_mac.py --no-plan       # /v1/plan répond 404
    python3 android/tools/mock_mac.py --disabled      # tout répond 503 disabled

Suit aussi le journal du contrat (2026-12-09 00:25Z) : code faux → 401 notPaired + remainingAttempts,
appareils importés seulement dans /v1/today, activeNow vrai pendant une pause, 413 tooLarge, Content-Length seulement.

Routes de test (boucle locale seulement) : POST /__mock/revoke (oublie tous les appareils),
POST /__mock/new-code (nouveau code d'appairage), GET /__mock/usage (dernier envoi d'usage reçu).
"""
import argparse
import datetime as dt
import hashlib
import json
import re
import secrets
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlparse

ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
DEVICE_ID = re.compile(r"^[a-z0-9._-]{1,64}$")
DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MAX_BODY = 2 * 1024 * 1024


def now():
    return dt.datetime.now().astimezone().replace(microsecond=0)


def iso(t):
    return t.isoformat()


def at(hour, minute=0, days=0):
    base = now().replace(hour=0, minute=0, second=0) + dt.timedelta(days=days)
    return base + dt.timedelta(hours=hour, minutes=minute)


class State:
    def __init__(self, args):
        self.lock = threading.Lock()
        self.args = args
        self.mac_id = str(uuid.uuid4())
        self.devices = {}  # sha256(token) -> device
        self.code = args.code
        self.code_expires = now() + dt.timedelta(minutes=10)
        self.code_failures = 0
        self.password_failures = 0
        self.locked_until = None
        self.paused = {}  # listId -> datetime
        self.stopped = set()
        self.usage = None
        self.lists = sample_lists()

    def new_code(self):
        self.code = "".join(secrets.choice(ALPHABET) for _ in range(8))
        self.code_expires = now() + dt.timedelta(minutes=10)
        self.code_failures = 0
        return self.code


def sample_lists():
    return [
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000001", "name": "Réseaux sociaux", "mode": "block", "protection": "password",
         "ranges": [{"weekdays": [1, 2, 3, 4, 5], "start": "09:00", "end": "18:00", "protection": "password"}],
         "apps": ["com.twitter.twitter-mac"], "sites": ["x.com", "*.instagram.com"], "quotaSecondsPerDay": 3600,
         "_active": True, "_until": (18, 0), "_used": 2100},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000002", "name": "Sas de nuit", "mode": "block", "protection": "locked",
         "ranges": [{"weekdays": [1, 2, 3, 4, 5, 6, 7], "start": "22:30", "end": "07:00", "protection": "locked"}],
         "apps": [], "sites": ["*"], "_active": False, "_next": ((22, 30, 0), (7, 0, 1))},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000003", "name": "Travail profond", "mode": "allowOnly", "protection": "password",
         "ranges": [{"weekdays": [1, 2, 3, 4], "start": "14:00", "end": "16:30", "protection": "password"}],
         "apps": ["com.microsoft.VSCode", "com.apple.Terminal"], "sites": ["github.com"], "_active": True, "_until": (16, 30)},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000004", "name": "Vidéo", "mode": "block", "protection": "none",
         "ranges": [], "apps": [], "sites": ["youtube.com", "netflix.com"], "quotaSecondsPerDay": 1800,
         "_active": False, "_used": 900},
    ]


def today_lists(state):
    out = []
    t = now()
    for l in state.lists:
        item = {k: v for k, v in l.items() if not k.startswith("_") and k not in ("ranges", "apps", "sites", "quotaSecondsPerDay")}
        paused = state.paused.get(l["id"])
        if paused and paused <= t:
            state.paused.pop(l["id"], None)
            paused = None
        active = l.get("_active", False) and l["id"] not in state.stopped
        item["activeNow"] = active  # reste vrai pendant une pause (contrat, journal 00:25Z)
        if active and "_until" in l:
            item["activeUntil"] = iso(at(*l["_until"]))
        if "_next" in l:
            (h1, m1, d1), (h2, m2, d2) = l["_next"]
            item["nextRange"] = {"start": iso(at(h1, m1, d1)), "end": iso(at(h2, m2, d2))}
        if "quotaSecondsPerDay" in l:
            limit = l["quotaSecondsPerDay"]
            used = l.get("_used", 0)
            item["quota"] = {"limitSeconds": limit, "usedSecondsTotal": used, "remainingSeconds": max(0, limit - used)}
        if paused:
            item["pausedUntil"] = iso(paused)
        out.append(item)
    return out


def sample_plan(day):
    return {
        "day": day, "revision": 3, "intention": "Finir la liaison téléphone",
        "items": [
            {"id": "a1", "title": "Relire le diff Android", "project": "Goalong", "estimateMinutes": 45, "status": "open",
             "nextAction": "Ouvrir les captures"},
            {"id": "a2", "title": "Répondre à Florent", "estimateMinutes": 15, "status": "done"},
            {"id": "a3", "title": "Préparer la démo", "project": "Goalong", "estimateMinutes": 60, "status": "open"},
            {"id": "a4", "title": "Ranger les reçus", "status": "moved", "toDay": "2026-12-10"},
        ],
        # Forme du Mac (PhoneLinkService.planPayload) : agenda = tableau trié, heures « HH:MM ».
        "agenda": [
            {"id": "s1", "title": "Travail profond : liaison", "start": "09:00", "end": "11:00", "state": "done", "fixed": False},
            {"id": "s2", "title": "Relire le diff Android", "start": "14:00", "end": "15:30", "state": "active", "fixed": False, "itemId": "a1"},
            {"id": "s3", "title": "Sport", "start": "18:00", "end": "19:00", "state": "planned", "fixed": True},
        ],
        "processes": [
            {"id": "p1", "title": "Lot A : liaison Mac", "project": "Goalong", "status": "running"},
            {"id": "p2", "title": "Lot B : app Android", "project": "Goalong", "status": "waitingForYou",
             "question": "Installer l'APK sur le Pixel ?"},
        ],
    }


def make_handler(state):
    class Handler(BaseHTTPRequestHandler):
        server_version = "GoalongMock/1"

        def log_message(self, fmt, *args):
            print("[mock-mac] " + (fmt % args), flush=True)

        # ---- réponses ----
        def send_json(self, status, obj):
            body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def error(self, status, code, message, retry=None, **extra):
            obj = {"error": code, "message": message}
            if retry is not None:
                obj["retryAfterSeconds"] = retry
            obj.update(extra)
            self.send_json(status, obj)

        def body(self):
            length = int(self.headers.get("Content-Length") or 0)
            if length <= 0 or length > MAX_BODY:
                return None
            try:
                return json.loads(self.rfile.read(length).decode("utf-8"))
            except (ValueError, UnicodeDecodeError):
                return None

        def device(self):
            auth = self.headers.get("Authorization", "")
            if not auth.startswith("Bearer "):
                return None
            digest = hashlib.sha256(auth[7:].strip().encode()).hexdigest()
            d = state.devices.get(digest)
            if d:
                d["lastSeen"] = iso(now())
            return d

        def loopback(self):
            return self.client_address[0] == "127.0.0.1"

        # ---- routes ----
        def do_GET(self):
            url = urlparse(self.path)
            q = parse_qs(url.query)
            with state.lock:
                if url.path == "/__mock/usage" and self.loopback():
                    return self.send_json(200, state.usage or {})
                if state.args.disabled:
                    return self.error(503, "disabled", "La liaison téléphone est coupée dans Goalong.")
                d = self.device()
                if d is None:
                    return self.error(401, "unauthorized", "Appareil inconnu : relie ce téléphone à nouveau.")
                day = (q.get("day") or [now().date().isoformat()])[0]
                if not DAY.match(day):
                    return self.error(400, "badRequest", "Jour invalide.")
                if url.path == "/v1/status":
                    return self.send_json(200, {"macName": state.args.mac_name, "goalongVersion": "0.6.90-mock", "linkVersion": 1,
                                                "now": iso(now()), "timeZone": "Europe/Paris",
                                                "device": {"id": d["id"], "name": d["name"], "lastSeen": d["lastSeen"]}})
                if url.path == "/v1/today":
                    phone = 0
                    if state.usage:
                        for x in state.usage.get("days", []):
                            if x.get("day") == day:
                                phone = int(x.get("screenOnSeconds", 0))
                    # Appareils importés seulement : le Mac n'y est pas en v1.
                    devices = [{"id": "pixel-11", "name": "Pixel 11 (Folio)", "platform": "android", "activeSeconds": 4320,
                                "asOf": iso(now() - dt.timedelta(minutes=7))}]
                    if phone:
                        devices.append({"id": d["id"], "name": d["name"], "platform": "android", "activeSeconds": phone, "asOf": iso(now())})
                    return self.send_json(200, {"day": day, "devices": devices,
                                                "totalActiveSeconds": sum(x["activeSeconds"] for x in devices),
                                                "lists": today_lists(state) if day == now().date().isoformat() else []})
                if url.path == "/v1/block-lists":
                    lists = [{k: v for k, v in l.items() if not k.startswith("_")} for l in state.lists]
                    return self.send_json(200, {"lists": lists})
                if url.path == "/v1/plan":
                    if state.args.no_plan:
                        return self.error(404, "notFound", "Pas de plan pour ce jour.")
                    return self.send_json(200, sample_plan(day))
            return self.error(404, "notFound", "Route inconnue.")

        def do_POST(self):
            url = urlparse(self.path)
            with state.lock:
                if url.path == "/__mock/revoke" and self.loopback():
                    state.devices.clear()
                    return self.send_json(200, {"ok": True})
                if url.path == "/__mock/new-code" and self.loopback():
                    return self.send_json(200, {"code": state.new_code()})
                if state.args.disabled:
                    return self.error(503, "disabled", "La liaison téléphone est coupée dans Goalong.")
                if self.headers.get("Transfer-Encoding"):
                    return self.error(400, "badRequest", "Corps Content-Length seulement (pas de chunked).")
                if int(self.headers.get("Content-Length") or 0) > MAX_BODY:
                    return self.error(413, "tooLarge", "Corps trop grand (2 Mo au plus).")
                payload = self.body()
                if url.path == "/v1/pair":
                    return self.pair(payload)
                d = self.device()
                if d is None:
                    return self.error(401, "unauthorized", "Appareil inconnu : relie ce téléphone à nouveau.")
                if payload is None or not isinstance(payload, dict):
                    return self.error(400, "badRequest", "JSON attendu.")
                if url.path == "/v1/device-usage":
                    return self.device_usage(d, payload)
                if url.path == "/v1/requests":
                    return self.request_(payload)
            return self.error(404, "notFound", "Route inconnue.")

        def pair(self, p):
            if not isinstance(p, dict):
                return self.error(400, "badRequest", "JSON attendu.")
            code = str(p.get("code", "")).upper().replace("-", "")
            if state.code is None or now() > state.code_expires:
                return self.error(401, "notPaired", "Aucun code en cours : sur le Mac, ouvrez Téléphone › Relier un téléphone.")
            if not secrets.compare_digest(code.replace(" ", ""), state.code):
                state.code_failures += 1
                left = 5 - state.code_failures
                if left <= 0:
                    state.code = None
                return self.error(401, "notPaired", "Code faux.", remainingAttempts=max(0, left))
            device_id = str(p.get("deviceId", ""))
            if not DEVICE_ID.match(device_id) or p.get("platform") not in ("android", "ios", "web"):
                return self.error(400, "badRequest", "deviceId ou platform invalide.")
            token = secrets.token_urlsafe(32)
            state.devices[hashlib.sha256(token.encode()).hexdigest()] = {
                "id": device_id, "name": str(p.get("deviceName") or "Téléphone")[:100], "platform": p["platform"],
                "appVersion": p.get("appVersion"), "lastSeen": iso(now())}
            state.code = None
            print(f"[mock-mac] relié : {device_id} ({p.get('deviceName')})", flush=True)
            return self.send_json(200, {"deviceToken": token, "macId": state.mac_id, "macName": state.args.mac_name,
                                        "goalongVersion": "0.6.90-mock", "linkVersion": 1})

        def device_usage(self, d, p):
            problems = []
            if p.get("schema") != 1:
                problems.append("schema doit valoir 1")
            dev = p.get("device") or {}
            if not DEVICE_ID.match(str(dev.get("id", ""))):
                problems.append("device.id invalide")
            elif dev.get("id") != d["id"]:
                problems.append("device.id différent de l'appareil relié")
            days = p.get("days")
            if not isinstance(days, list) or not 1 <= len(days) <= 31:
                problems.append("days : 1 à 31 jours")
            else:
                for x in days:
                    if not DAY.match(str(x.get("day", ""))):
                        problems.append("jour invalide")
                    for h in x.get("hours", []):
                        if not 0 <= h.get("hour", -1) <= 23 or not 0 <= h.get("seconds", -1) <= 3600:
                            problems.append("heure invalide")
                    if not 0 <= x.get("screenOnSeconds", 0) <= 90000:
                        problems.append("screenOnSeconds invalide")
            if problems:
                return self.error(400, "badRequest", "Fichier d'usage invalide : " + ", ".join(sorted(set(problems))) + ".")
            state.usage = p
            today = next((x for x in days if x["day"] == now().date().isoformat()), None)
            print(f"[mock-mac] usage reçu : {len(days)} jour(s), aujourd'hui {today and today.get('screenOnSeconds')} s, "
                  f"{today and len(today.get('apps', []))} app(s)", flush=True)
            quotas = [{"listId": l["id"], "otherDevicesUsedSeconds": l.get("_used", 0), "asOf": iso(now())}
                      for l in state.lists if "quotaSecondsPerDay" in l]
            return self.send_json(200, {"accepted": True, "quotas": quotas})

        def request_(self, p):
            kind = p.get("kind")
            lst = next((l for l in state.lists if l["id"] == p.get("listId")), None)
            if lst is None:
                return self.error(404, "notFound", "Liste inconnue.")
            # Ordre des refus du Mac (journal du contrat, 00:40Z), avant tout essai de mot de passe.
            if kind not in ("pause", "stopOnce") or (kind == "pause" and p.get("minutes") not in (5, 15)) \
                    or not isinstance(p.get("password"), str) or not p.get("password"):
                return self.error(400, "badRequest", "Demande invalide.")
            current = next((x for x in today_lists(state) if x["id"] == lst["id"]), {})
            if not current.get("activeNow") and not (current.get("quota") or {}).get("remainingSeconds", 1) == 0:
                return self.error(400, "badRequest", "« %s » ne bloque pas en ce moment." % lst["name"])
            if lst["protection"] != "password":
                return self.error(403, "locked", "« %s » ne se lève pas avec le code (verrouillée, difficile ou libre)." % lst["name"])
            t = now()
            if state.locked_until and t < state.locked_until:
                wait = int((state.locked_until - t).total_seconds()) + 1
                return self.error(429, "throttled", "Trop d'essais. Réessaie dans %d s." % wait, retry=wait)
            if not secrets.compare_digest(str(p.get("password", "")), state.args.password):
                state.password_failures += 1
                left = 5 - state.password_failures
                if left <= 0:
                    state.password_failures = 0
                    state.locked_until = t + dt.timedelta(seconds=60)
                    return self.error(429, "throttled", "Trop d'essais. Réessaie dans 60 s.", retry=60)
                return self.error(403, "wrongPassword", "Mot de passe faux. Attention aux majuscules. Encore %d essai(s)." % left,
                                  remainingAttempts=left)
            state.password_failures = 0
            if kind == "pause":
                until = t + dt.timedelta(minutes=p["minutes"])
                state.paused[lst["id"]] = until
                return self.send_json(200, {"status": "applied", "pausedUntil": iso(until)})
            state.stopped.add(lst["id"])
            return self.send_json(200, {"status": "applied"})

    return Handler


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=47731)
    ap.add_argument("--code", default="ABCDEFGH")
    ap.add_argument("--password", default="test123")
    ap.add_argument("--mac-name", default="MacBook de test")
    ap.add_argument("--link-host", default="10.0.2.2", help="adresse mise dans le lien (10.0.2.2 = hôte vu de l'émulateur)")
    ap.add_argument("--no-plan", action="store_true")
    ap.add_argument("--disabled", action="store_true")
    args = ap.parse_args()
    if args.host == "0.0.0.0":
        ap.error("jamais 0.0.0.0 (contrat) : donne une adresse précise")
    state = State(args)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(state))
    link = "goalong-link://pair?v=1&host=%s&port=%d&code=%s&mac=%s" % (args.link_host, args.port, args.code, quote(args.mac_name))
    print(f"[mock-mac] écoute sur http://{args.host}:{args.port}", flush=True)
    print(f"[mock-mac] lien : {link}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
