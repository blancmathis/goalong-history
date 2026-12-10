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
    python3 android/tools/mock_mac.py --auto-answer accept --auto-after 8   # une demande de modification en attente est acceptée après 8 s
    python3 android/tools/mock_mac.py --ask-seconds 20 --ask-cooldown 5     # fenêtre de 20 s, 5 s d'attente après un refus

Suit le journal du contrat jusqu'au 2026-12-09 22:25Z (lot M), sauf la page web du lot H (15:20Z : `GET /`,
Origin de la page, `POST /v1/unpair`), que l'app Android n'utilise pas :
- 22:25Z : demande de modification d'une liste. `id` sur chaque plage de /v1/block-lists ;
  `POST /v1/requests` `{"kind":"change","listId","change":{addRange|removeRange|setQuota}}` sans mot de passe
  (400 s'il est envoyé) → 200 applied (le changement renforce, ou rien ne protège ce qu'il affaiblit) ou
  202 pending (+ secondsLeft) ; `GET /v1/requests/<id>` ; `POST /v1/requests/<id>/cancel`. Refus dans l'ordre
  400, 503, 404, 403 locked (plage « Verrouillé », liste à plage « Verrouillé », blocage en cours), 429 (une
  demande déjà ouverte, 60 s après un refus / une expiration / une annulation, 6 fenêtres par heure).
  Ici, « sur le Mac » = `POST /__mock/change/accept|decline|fail`, ou `--auto-answer`.
  La liste « Jeux » (mot de passe, pas de blocage en cours) sert à l'essai : y retirer la plage ou monter le
  quota → en attente ; y ajouter une plage ou baisser le quota → appliqué tout de suite.

Avant cela :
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
POST /__mock/new-code (nouveau code d'appairage), GET /__mock/usage (dernier envoi d'usage reçu),
POST /__mock/change/accept|decline|fail (réponse du Mac à la demande de modification ouverte).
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
ASKS_PER_HOUR = 6  # fenêtres « Demande de modification » par heure
KEEP_REQUEST_SECONDS = 3600  # une demande finie reste lisible 1 h
QUOTA_MIN, QUOTA_MAX = 60, 43200
CLOCK = re.compile(r"^(\d{2}):(\d{2})$")
REQUEST_PATH = re.compile(r"^/v1/requests/([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})(/cancel)?$")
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
        # Demandes de modification (en mémoire seulement, comme sur le Mac).
        self.requests = {}  # requestId (majuscules) -> demande
        self.ask_times = []  # ouvertures de fenêtre de la dernière heure (horloge monotone)
        self.ask_blocked_until = 0.0  # 60 s après un refus, une expiration ou une annulation

    def new_code(self):
        self.code = "".join(secrets.choice(ALPHABET) for _ in range(8))
        self.code_expires = now() + dt.timedelta(minutes=10)
        self.code_failures = 0
        return self.code


def sample_lists():
    return [
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000001", "name": "Réseaux sociaux", "mode": "block", "protection": "password",
         "ranges": [{"id": "9a000000-0000-4000-8000-000000000101", "weekdays": [1, 2, 3, 4, 5], "start": "09:00", "end": "18:00", "protection": "password"}],
         "apps": ["com.twitter.twitter-mac"], "sites": ["x.com", "*.instagram.com"], "quotaSecondsPerDay": 3600,
         "androidPackages": ["com.instagram.android"],
         "_active": True, "_until": (18, 0), "_used": 2100},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000002", "name": "Sas de nuit", "mode": "block", "protection": "locked",
         "ranges": [{"id": "9a000000-0000-4000-8000-000000000201", "weekdays": [1, 2, 3, 4, 5, 6, 7], "start": "22:30", "end": "07:00", "protection": "locked"}],
         "apps": [], "sites": ["*"], "androidPackages": [], "_active": False, "_next": ((22, 30, 0), (7, 0, 1))},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000003", "name": "Travail profond", "mode": "allowOnly", "protection": "password",
         "ranges": [{"id": "9a000000-0000-4000-8000-000000000301", "weekdays": [1, 2, 3, 4], "start": "14:00", "end": "16:30", "protection": "password"}],
         "apps": ["com.microsoft.VSCode", "com.apple.Terminal"], "sites": ["github.com"], "androidPackages": [],
         "_active": True, "_until": (16, 30)},
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000004", "name": "Vidéo", "mode": "block", "protection": "none",
         "ranges": [], "apps": [], "sites": ["youtube.com", "netflix.com"], "quotaSecondsPerDay": 1800,
         "androidPackages": ["com.google.android.youtube", "com.netflix.mediaclient"],
         "_active": False, "_used": 900},
        # Protégée par mot de passe et sans blocage en cours : l'affaiblir ouvre une demande (202).
        {"id": "6f1d2c1e-1111-4a6b-9c3e-0a0000000005", "name": "Jeux", "mode": "block", "protection": "password",
         "ranges": [{"id": "9a000000-0000-4000-8000-000000000501", "weekdays": [6, 7], "start": "10:00", "end": "12:00", "protection": "password"},
                    {"id": "9a000000-0000-4000-8000-000000000502", "weekdays": [3], "start": "20:00", "end": "21:00", "protection": "none"}],
         "apps": ["com.valvesoftware.steam"], "sites": [], "quotaSecondsPerDay": 2700, "androidPackages": [],
         "_active": False, "_used": 600},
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


# ---- Demande de modification d'une liste (journal 22:25Z) ----

def whole(value):
    """Entier JSON (jamais un booléen, jamais 1.5)."""
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value != int(value):
        return None
    return int(value)


def clock_minute(text):
    m = CLOCK.match(text) if isinstance(text, str) else None
    if not m:
        return None
    hour, minute = int(m.group(1)), int(m.group(2))
    if minute >= 60 or hour > 24 or (hour == 24 and minute != 0):
        return None
    return hour * 60 + minute


def parse_change(value):
    """Rend (changement, None) ou (None, message du refus 400)."""
    if not isinstance(value, dict) or not isinstance(value.get("type"), str):
        return None, "change doit être un objet avec type."
    kind = value["type"]
    if kind == "addRange":
        raw = value.get("weekdays")
        if not isinstance(raw, list) or not 1 <= len(raw) <= 7:
            return None, "weekdays : de 1 à 7 jours."
        days = [whole(x) for x in raw]
        if None in days or len(set(days)) != len(days) or not set(days) <= set(range(1, 8)):
            return None, "weekdays : entiers de 1 (lundi) à 7 (dimanche), sans doublon."
        start = clock_minute(value.get("start"))
        if start is None or start >= 1440:
            return None, "start doit valoir HH:MM, de 00:00 à 23:59."
        if clock_minute(value.get("end")) is None:
            return None, "end doit valoir HH:MM, de 00:00 à 24:00."
        protection = value.get("protection", "none")
        if protection == "locked":
            return None, "Une plage « Verrouillé » se crée sur le Mac seulement."
        if protection not in ("none", "password"):
            return None, "protection doit valoir none ou password."
        return {"type": kind, "weekdays": sorted(days), "start": value["start"], "end": value["end"], "protection": protection}, None
    if kind == "removeRange":
        try:
            return {"type": kind, "rangeId": str(uuid.UUID(str(value.get("rangeId"))))}, None
        except ValueError:
            return None, "rangeId manquant ou invalide."
    if kind == "setQuota":
        if "quotaSecondsPerDay" not in value:
            return None, "quotaSecondsPerDay manquant (un nombre, ou null)."
        raw = value["quotaSecondsPerDay"]
        if raw is None:
            return {"type": kind, "quota": None}, None
        seconds = whole(raw)
        if seconds is None or seconds % 60 or not QUOTA_MIN <= seconds <= QUOTA_MAX:
            return None, "quotaSecondsPerDay : un multiple de 60, de 60 à 43200, ou null."
        return {"type": kind, "quota": seconds}, None
    return None, "change.type doit valoir addRange, removeRange ou setQuota."


def list_shape(lst):
    """Ce qu'une demande peut changer : sert à voir qu'une liste a bougé pendant l'attente."""
    return json.dumps({"ranges": lst["ranges"], "quota": lst.get("quotaSecondsPerDay")}, sort_keys=True)


def apply_change(lst, change):
    if change["type"] == "addRange":
        lst["ranges"].append({"id": str(uuid.uuid4()), "weekdays": change["weekdays"], "start": change["start"],
                              "end": change["end"], "protection": change["protection"]})
    elif change["type"] == "removeRange":
        lst["ranges"] = [r for r in lst["ranges"] if r["id"].lower() != change["rangeId"]]
    elif change["quota"] is None:
        lst.pop("quotaSecondsPerDay", None)
    else:
        lst["quotaSecondsPerDay"] = change["quota"]


def finish_request(state, record, status, message=None):
    record.update(status=status, message=message, deadline=None, ended=time.monotonic())
    if status in ("declined", "expired"):
        state.ask_blocked_until = time.monotonic() + state.args.ask_cooldown
    print(f"[mock-mac] demande {record['id']} : {status}", flush=True)


def answer_request(state, record, how):
    """La réponse du membre dans la fenêtre du Mac (ici : route de test ou --auto-answer)."""
    if how == "decline":
        return finish_request(state, record, "declined", "Refusé sur le Mac. Rien n’a changé.")
    lst = next((l for l in state.lists if l["id"] == record["listId"]), None)
    if how == "fail" or lst is None or list_shape(lst) != record["shape"]:
        return finish_request(state, record, "failed",
                              "La liste a changé sur le Mac pendant la demande. Rien n’a été appliqué : relisez la liste, puis redemandez.")
    apply_change(lst, record["change"])
    return finish_request(state, record, "applied")


def settle_requests(state):
    """Expirations, réponse automatique, oubli des demandes finies depuis plus d'1 h."""
    t = time.monotonic()
    for record in list(state.requests.values()):
        if record["status"] == "pending":
            auto = state.args.auto_answer
            if auto and t >= record["opened"] + state.args.auto_after:
                answer_request(state, record, auto)
            elif t >= record["deadline"]:
                finish_request(state, record, "expired", "Pas de réponse sur le Mac à temps. Rien n’a changé.")
        elif t - record["ended"] >= KEEP_REQUEST_SECONDS:
            del state.requests[record["id"]]


def cancel_requests_of(state, device_id=None):
    """Appareil retiré : sa demande ouverte se ferme, ses demandes sont oubliées."""
    for record in list(state.requests.values()):
        if device_id is None or record["deviceId"] == device_id:
            del state.requests[record["id"]]


def request_payload(record, full=True):
    out = {"requestId": record["id"], "status": record["status"]}
    if full:
        out.update(kind="change", listId=record["listId"])
    if record["status"] == "pending":
        out["secondsLeft"] = max(0, int(-(-(record["deadline"] - time.monotonic()) // 1)))
    if record.get("message"):
        out["message"] = record["message"]
    return out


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
                asked = REQUEST_PATH.match(url.path)
                if asked and not asked.group(2):
                    return self.change_status(d, asked.group(1), cancel=False)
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
                    cancel_requests_of(state)
                    return self.send_json(200, {"ok": True})
                if url.path.startswith("/__mock/change/") and self.loopback():
                    how = url.path.rsplit("/", 1)[1]
                    settle_requests(state)
                    record = next((r for r in state.requests.values() if r["status"] == "pending"), None)
                    if record is None or how not in ("accept", "decline", "fail"):
                        return self.send_json(404, {"ok": False})
                    answer_request(state, record, how)
                    return self.send_json(200, {"ok": True, "status": record["status"]})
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
                asked = REQUEST_PATH.match(url.path)
                if asked and asked.group(2):
                    return self.change_status(d, asked.group(1), cancel=True)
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

        def change_(self, d, p):
            """POST /v1/requests, kind « change » (journal 22:25Z). Ordre des refus : 400, 503, 404, 403, 429."""
            settle_requests(state)
            if "password" in p:
                return self.error(400, "badRequest", "Le mot de passe se tape sur le Mac : ne l’envoyez pas dans une demande de modification.")
            try:
                list_id = str(uuid.UUID(str(p.get("listId"))))
            except ValueError:
                return self.error(400, "badRequest", "listId manquant ou invalide.")
            change, problem = parse_change(p.get("change"))
            if problem:
                return self.error(400, "badRequest", problem)
            lst = next((l for l in state.lists if l["id"] == list_id), None)
            if lst is None:
                return self.error(404, "notFound", "Liste inconnue sur le Mac.")
            current = lst.get("quotaSecondsPerDay")
            nothing = False  # rien à changer : la même demande renvoyée après une coupure
            weakens = False  # le changement affaiblit la liste…
            guarded = False  # … et un mot de passe protège ce qu'il affaiblit
            if change["type"] == "addRange":
                nothing = any(set(r["weekdays"]) == set(change["weekdays"]) and r["start"] == change["start"]
                              and clock_minute(r["end"]) % 1440 == clock_minute(change["end"]) % 1440
                              and r.get("protection", "none") == change["protection"] for r in lst["ranges"])
            elif change["type"] == "removeRange":
                rng = next((r for r in lst["ranges"] if r["id"].lower() == change["rangeId"]), None)
                if rng is None:
                    return self.error(404, "notFound", "Plage inconnue sur le Mac : relisez la liste.")
                if rng.get("protection") == "locked":
                    return self.error(403, "locked", "Une plage « Verrouillé » ne se retire jamais par une demande. Rien n’a changé.")
                weakens = True
                guarded = rng.get("protection") == "password"
            else:
                quota = change["quota"]
                if quota is None and lst.get("_earn"):
                    return self.error(400, "badRequest", "Cette liste a du temps gagné ou une alerte de fin de quota : retirez le quota sur le Mac.")
                nothing = quota == current
                # Le quota est un temps PERMIS : le monter ou le créer affaiblit, le baisser ou le retirer renforce.
                weakens = quota is not None and (current is None or quota > current)
                guarded = lst["protection"] == "password" or any(r.get("protection") == "password" for r in lst["ranges"])
            if weakens and not nothing:
                blocking = lst.get("_active") and lst["id"] not in state.stopped and lst["protection"] in ("password", "locked")
                if blocking or any(r.get("protection") == "locked" for r in lst["ranges"]):
                    return self.error(403, "locked", "« %s » ne s’affaiblit pas par une demande : plage « Verrouillé » ou « Difficile », "
                                                     "blocage en cours ou programme verrouillé. Rien n’a changé." % lst["name"])
            t = time.monotonic()
            record = {"id": str(uuid.uuid4()).upper(), "deviceId": d["id"], "listId": lst["id"], "status": "applied", "message": None,
                      "change": change, "shape": list_shape(lst), "opened": t, "deadline": None, "ended": t}
            if weakens and guarded and not nothing:
                # Une fenêtre à la fois ; 60 s après un refus, une expiration ou une annulation ; 6 par heure.
                state.ask_times = [x for x in state.ask_times if t - x < 3600]
                open_ = next((r for r in state.requests.values() if r["status"] == "pending"), None)
                wait, text = None, "Une autre demande est ouverte sur le Mac, ou une demande vient d’être refusée. Réessayez après l’attente."
                if open_ is not None:
                    wait = open_["deadline"] - t
                elif t < state.ask_blocked_until:
                    wait = state.ask_blocked_until - t
                elif len(state.ask_times) >= ASKS_PER_HOUR:
                    wait = state.ask_times[0] + 3600 - t
                    text = "Trop de demandes en une heure. Réessayez après l’attente, ou faites le changement sur le Mac."
                if wait is not None:
                    return self.error(429, "throttled", text, retry=max(1, int(-(-wait // 1))))
                state.ask_times.append(t)
                record.update(status="pending", deadline=t + state.args.ask_seconds, ended=None)
                state.requests[record["id"]] = record
                print(f"[mock-mac] demande {record['id']} de « {d['name']} » en attente : {json.dumps(change, ensure_ascii=False)} "
                      f"sur « {lst['name']} » (POST /__mock/change/accept|decline)", flush=True)
                return self.send_json(202, request_payload(record, full=False))
            if not nothing:
                apply_change(lst, change)
                print(f"[mock-mac] appliqué tout de suite sur « {lst['name']} » : {json.dumps(change, ensure_ascii=False)}", flush=True)
            state.requests[record["id"]] = record
            return self.send_json(200, request_payload(record, full=False))

        def change_status(self, d, request_id, cancel):
            """GET /v1/requests/<id> et POST /v1/requests/<id>/cancel : la demande de ce téléphone, ou 404."""
            settle_requests(state)
            record = state.requests.get(request_id.upper())
            if record is None or record["deviceId"] != d["id"]:
                return self.error(404, "notFound", "Demande inconnue sur le Mac : relisez la liste pour connaître son état.")
            if cancel and record["status"] == "pending":
                finish_request(state, record, "expired", "Demande annulée depuis le téléphone. Rien n’a changé.")
            return self.send_json(200, request_payload(record))

        def request_(self, d, p):
            if p.get("kind") == "change":
                return self.change_(d, p)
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
    ap.add_argument("--auto-answer", choices=("accept", "decline", "fail"),
                    help="réponse donnée « sur le Mac » à une demande de modification en attente, après --auto-after secondes")
    ap.add_argument("--auto-after", type=float, default=8, metavar="SECONDES")
    ap.add_argument("--ask-seconds", type=float, default=300, metavar="SECONDES", help="durée de la fenêtre de demande (le vrai Mac : 300 s)")
    ap.add_argument("--ask-cooldown", type=float, default=60, metavar="SECONDES",
                    help="attente après un refus, une expiration ou une annulation (le vrai Mac : 60 s)")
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
