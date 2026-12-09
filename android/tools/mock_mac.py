#!/usr/bin/env python3
"""Faux serveur Mac pour tester Goalong Android (contrat « Liaison téléphone » v1).

Stdlib seulement. Écoute sur 127.0.0.1 par défaut (jamais 0.0.0.0 sans --host explicite).
Depuis l'émulateur Android, le Mac de test est 10.0.2.2.

    python3 android/tools/mock_mac.py                 # port 47731, code ABCDEFGH, mot de passe test123
    python3 android/tools/mock_mac.py --no-plan       # /v1/plan répond 404
    python3 android/tools/mock_mac.py --disabled      # tout répond 503 disabled
    python3 android/tools/mock_mac.py --stall-requests 10   # /v1/requests attend 10 s, puis 503 timedOut : rien n'est appliqué
    python3 android/tools/mock_mac.py --stall-requests 10 --old-mac   # Mac d'avant 10:55Z : 503 disabled
    python3 android/tools/mock_mac.py --usage-write-fails   # /v1/device-usage répond 503 (écriture impossible)

Suit le journal du contrat jusqu'au 2026-12-09 10:55Z :
- 10:55Z : requête restée en attente → 503 timedOut ; `androidPackages` dans /v1/block-lists ; `listUsage`
  contrôlé (listId uuid, une fois, secondes de 0 à 90000).
- 00:25Z, 00:40Z : code faux → 401 notPaired + remainingAttempts, appareils importés seulement dans /v1/today,
  activeNow vrai pendant une pause, Content-Length seulement, ordre des refus de /v1/requests, forme de /v1/plan.
- 05:15Z : 413 tooLarge pour un corps > 8 Ko (2 Mo pour /v1/device-usage), refusé dès Content-Length.
- 05:26Z : Host = hôte:port exact, Content-Type application/json sur chaque POST, jamais d'Origin (400 ; ces
  refus ne comptent pas comme un code faux) ; 16 connexions au plus et 4 par adresse (la 5e est fermée sans
  réponse) ; en-têtes > 16 Ko → 413 ; usage accepté de aujourd'hui − 62 à aujourd'hui + 1 ; 5 mots de passe
  faux par 24 h et par appareil, puis 429 (jusqu'à 24 h, même avec le bon mot de passe ; relier de nouveau
  remet à zéro).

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
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlparse

ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
DEVICE_ID = re.compile(r"^[a-z0-9._-]{1,64}$")
DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MAX_BODY = 2 * 1024 * 1024  # POST /v1/device-usage
MAX_SMALL_BODY = 8 * 1024  # tout autre POST
MAX_HEADERS = 16 * 1024
MAX_CONNECTIONS = 16
MAX_PER_ADDRESS = 4
USAGE_PAST_DAYS = 62
DEVICE_WRONG_PASSWORDS = 5
JSON_TYPE = re.compile(r"^application/json(\s*;\s*charset=utf-8)?$", re.IGNORECASE)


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
        # En-tête Host attendu : hôte:port du lien (QR), ou l'adresse d'écoute (tests en boucle locale).
        self.hosts = {"%s:%d" % (h, args.port) for h in (args.host, args.link_host)}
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
         "androidPackages": ["com.instagram.android"],
         "_active": True, "_until": (18, 0), "_used": 2100},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000002", "name": "Sas de nuit", "mode": "block", "protection": "locked",
         "ranges": [{"weekdays": [1, 2, 3, 4, 5, 6, 7], "start": "22:30", "end": "07:00", "protection": "locked"}],
         "apps": [], "sites": ["*"], "androidPackages": [], "_active": False, "_next": ((22, 30, 0), (7, 0, 1))},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000003", "name": "Travail profond", "mode": "allowOnly", "protection": "password",
         "ranges": [{"weekdays": [1, 2, 3, 4], "start": "14:00", "end": "16:30", "protection": "password"}],
         "apps": ["com.microsoft.VSCode", "com.apple.Terminal"], "sites": ["github.com"], "androidPackages": [],
         "_active": True, "_until": (16, 30)},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000004", "name": "Vidéo", "mode": "block", "protection": "none",
         "ranges": [], "apps": [], "sites": ["youtube.com", "netflix.com"], "quotaSecondsPerDay": 1800,
         "androidPackages": ["com.google.android.youtube", "com.netflix.mediaclient"],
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
             "nextAction": "Ouvrir les captures", "doneWhen": "Revue écrite"},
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


class MockServer(ThreadingHTTPServer):
    """16 connexions ouvertes au plus, 4 par adresse ; une connexion en trop est fermée sans réponse."""
    daemon_threads = True

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.open_lock = threading.Lock()
        self.open_by_address = {}

    def process_request(self, request, client_address):
        ip = client_address[0]
        with self.open_lock:
            mine = self.open_by_address.get(ip, 0)
            refuse = mine >= MAX_PER_ADDRESS or sum(self.open_by_address.values()) >= MAX_CONNECTIONS
            if not refuse:
                self.open_by_address[ip] = mine + 1
        if refuse:
            print(f"[mock-mac] connexion en trop de {ip} : fermée sans réponse", flush=True)
            self.shutdown_request(request)
            return
        super().process_request(request, client_address)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            ip = client_address[0]
            with self.open_lock:
                left = self.open_by_address.get(ip, 1) - 1
                if left > 0:
                    self.open_by_address[ip] = left
                else:
                    self.open_by_address.pop(ip, None)


def make_handler(state):
    class Handler(BaseHTTPRequestHandler):
        server_version = "GoalongMock/1"
        timeout = 30  # une connexion muette ne reste pas ouverte pour toujours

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

        def refused_early(self, post, path):
            """Refus avant toute route (journal 05:15Z, 05:26Z). Aucun ne compte comme un code d'appairage faux."""
            size = len(self.requestline) + 2 + sum(len(k) + len(v) + 4 for k, v in self.headers.items())
            if size > MAX_HEADERS:
                self.error(413, "tooLarge", "En-têtes trop grands (16 Ko au plus).")
                return True
            if self.headers.get("Host", "") not in state.hosts:
                self.error(400, "badRequest", "En-tête Host inattendu : il faut l'adresse et le port du QR code.")
                return True
            if self.headers.get("Origin") is not None:
                self.error(400, "badRequest", "En-tête Origin refusé : pas de client web en v1.")
                return True
            if not post:
                return False
            if self.headers.get("Transfer-Encoding"):
                self.error(400, "badRequest", "Corps Content-Length seulement (pas de chunked).")
                return True
            if not JSON_TYPE.match(self.headers.get("Content-Type", "").strip()):
                self.error(400, "badRequest", "Content-Type application/json attendu.")
                return True
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                self.error(400, "badRequest", "Content-Length invalide.")
                return True
            limit = MAX_BODY if path == "/v1/device-usage" else MAX_SMALL_BODY
            if length > limit:
                # Refus dès l'en-tête. Le faux Mac vide quand même ce que le client a déjà écrit : sans cela,
                # la fermeture couperait la connexion avant que le client lise le 413.
                self.drain(min(length, 4 * MAX_BODY))
                self.error(413, "tooLarge", "Corps trop grand (%d Ko au plus)." % (limit // 1024))
                return True
            return False

        def drain(self, count):
            self.connection.settimeout(2)
            try:
                while count > 0:
                    chunk = self.rfile.read(min(count, 65536))
                    if not chunk:
                        break
                    count -= len(chunk)
            except OSError:
                pass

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
                if self.refused_early(False, url.path):
                    return None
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
            if url.path == "/v1/requests" and state.args.stall_requests > 0 and not state.args.disabled:
                # Requête restée en attente côté Mac : rien n'est appliqué, puis 503 timedOut (journal 10:55Z ;
                # 503 disabled pour un Mac plus ancien, journal 05:26Z).
                time.sleep(state.args.stall_requests)
                self.drain(int(self.headers.get("Content-Length") or 0))
                return self.error(503, "disabled" if state.args.old_mac else "timedOut",
                                  "Le Mac a répondu trop tard : rien n’a été appliqué. Réessayez.")
            with state.lock:
                if url.path == "/__mock/revoke" and self.loopback():
                    state.devices.clear()
                    return self.send_json(200, {"ok": True})
                if url.path == "/__mock/new-code" and self.loopback():
                    return self.send_json(200, {"code": state.new_code()})
                if state.args.disabled:
                    return self.error(503, "disabled", "La liaison téléphone est coupée dans Goalong.")
                if self.refused_early(True, url.path):
                    return None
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
                    return self.request_(d, payload)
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
            # Relier de nouveau le même deviceId remplace son ancien jeton, et remet à zéro son compteur
            # de mots de passe faux.
            for digest in [k for k, v in state.devices.items() if v["id"] == device_id]:
                del state.devices[digest]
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
                today_ = now().date()
                first, last = today_ - dt.timedelta(days=USAGE_PAST_DAYS), today_ + dt.timedelta(days=1)
                for x in days:
                    try:
                        if not DAY.match(str(x.get("day", ""))):
                            raise ValueError
                        # Fenêtre du Mac : de aujourd'hui − 62 à aujourd'hui + 1 (jour du Mac).
                        if not first <= dt.date.fromisoformat(x["day"]) <= last:
                            problems.append("jour hors de la fenêtre acceptée (aujourd'hui − 62 à aujourd'hui + 1)")
                    except ValueError:
                        problems.append("jour invalide")
                    for h in x.get("hours", []):
                        if not 0 <= h.get("hour", -1) <= 23 or not 0 <= h.get("seconds", -1) <= 3600:
                            problems.append("heure invalide")
                    if not 0 <= x.get("screenOnSeconds", 0) <= 90000:
                        problems.append("screenOnSeconds invalide")
                    seen = set()
                    for u in x.get("listUsage", []):
                        try:
                            lid = uuid.UUID(str(u.get("listId", "")))
                        except ValueError:
                            lid = None
                        if lid is None or lid in seen:
                            problems.append("listId invalide ou en double")
                        seen.add(lid)
                        s = u.get("seconds", 0)
                        if isinstance(s, bool) or not isinstance(s, (int, float)) or not 0 <= s <= 90000:
                            problems.append("listUsage : secondes invalides")
            if problems:
                # Rien n'est écrit.
                return self.error(400, "badRequest", "Fichier d’usage invalide : " + ", ".join(sorted(set(problems))) + ".")
            if state.args.usage_write_fails:
                return self.error(503, "disabled", "Le Mac n'a pas pu enregistrer l'usage. Réessayez plus tard.")
            state.usage = p
            today = next((x for x in days if x["day"] == now().date().isoformat()), None)
            print(f"[mock-mac] usage reçu : {len(days)} jour(s), aujourd'hui {today and today.get('screenOnSeconds')} s, "
                  f"{today and len(today.get('apps', []))} app(s)", flush=True)
            quotas = [{"listId": l["id"], "otherDevicesUsedSeconds": l.get("_used", 0), "asOf": iso(now())}
                      for l in state.lists if "quotaSecondsPerDay" in l]
            return self.send_json(200, {"accepted": True, "quotas": quotas})

        def request_(self, d, p):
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
            # Par appareil : 5 mots de passe faux par 24 h, puis 429 jusqu'à 24 h, même avec le bon mot de passe.
            day_ = dt.timedelta(hours=24)
            wrong = [x for x in d.get("wrongPasswords", []) if t - x < day_]
            d["wrongPasswords"] = wrong
            if len(wrong) >= DEVICE_WRONG_PASSWORDS:
                wait = max(1, int((wrong[0] + day_ - t).total_seconds()))
                return self.error(429, "throttled", "Trop de mots de passe faux depuis ce téléphone. Réessayez dans %d s." % wait, retry=wait)
            if state.locked_until and t < state.locked_until:
                wait = int((state.locked_until - t).total_seconds()) + 1
                return self.error(429, "throttled", "Trop d'essais. Réessayez dans %d s." % wait, retry=wait)
            if not secrets.compare_digest(str(p.get("password", "")), state.args.password):
                wrong.append(t)
                if len(wrong) >= DEVICE_WRONG_PASSWORDS:
                    state.password_failures = 0
                    wait = int(day_.total_seconds())
                    return self.error(429, "throttled", "Trop de mots de passe faux depuis ce téléphone. Réessayez dans %d s." % wait, retry=wait)
                state.password_failures += 1
                left = 5 - state.password_failures
                if left <= 0:
                    state.password_failures = 0
                    state.locked_until = t + dt.timedelta(seconds=60)
                    return self.error(429, "throttled", "Trop d'essais. Réessayez dans 60 s.", retry=60)
                left = min(left, DEVICE_WRONG_PASSWORDS - len(wrong))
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
    ap.add_argument("--stall-requests", type=float, default=0, metavar="SECONDES",
                    help="/v1/requests attend ce temps puis répond 503 sans rien appliquer (le vrai Mac : 10 s)")
    ap.add_argument("--usage-write-fails", action="store_true", help="/v1/device-usage répond 503 (écriture impossible)")
    ap.add_argument("--old-mac", action="store_true", help="Mac d'avant le journal 10:55Z : une requête restée en attente répond 503 disabled")
    args = ap.parse_args()
    if args.host == "0.0.0.0":
        ap.error("jamais 0.0.0.0 (contrat) : donne une adresse précise")
    state = State(args)
    server = MockServer((args.host, args.port), make_handler(state))
    link = "goalong-link://pair?v=1&host=%s&port=%d&code=%s&mac=%s" % (args.link_host, args.port, args.code, quote(args.mac_name))
    print(f"[mock-mac] écoute sur http://{args.host}:{args.port}", flush=True)
    print(f"[mock-mac] lien : {link}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
