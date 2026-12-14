# Goalong pour Android (ai.goalong.companion)

App compagnon de Goalong (Mac). Elle suit le contrat « Liaison téléphone » v1 (HTTP + JSON sur Tailscale).

```
Téléphone (cette app)                         Mac (Goalong)
 Relier · Aujourd'hui · Limites ·   Tailscale   serveur « Liaison téléphone »
 À faire · Réglages            ── HTTP JSON ──▶ port 47731, jeton par appareil
 usage du téléphone (15 min)   ◀── données ───  listes, quotas, plan
```

## Écrans
- **Relier** : QR (scanner Google Play services, sans permission caméra), lien `goalong-link://pair?…` collé ou ouvert, ou adresse Tailscale + code `ABCD-EFGH`.
- **Aujourd'hui** : temps d'écran du jour (Mac + téléphones), par appareil, limites actives.
- **Limites** : état de chaque liste, quota commun, plages. Pause 5 / 15 min ou « Arrêter cette fois » avec le mot de passe Goalong (listes « Mot de passe » seulement).
- **Demander une modification** (lot N, depuis « Limites ») : ajouter ou retirer une plage, régler le quota du jour d'une liste. Ce qui renforce (plage en plus, quota plus bas ou retiré) est appliqué tout de suite ; ce qui affaiblit une liste protégée par mot de passe ouvre la fenêtre « Demande de modification » sur le Mac : « Validez sur votre Mac ». Aucun mot de passe ne se tape ni ne part d'ici. Suivi de la demande : en attente (temps restant, « Annuler la demande »), acceptée, refusée, expirée, annulée, acceptée mais pas appliquée ; il reste visible en haut de « Limites » et reprend si l'app a été fermée.
- **À faire** : plan du jour du Mac, en lecture seule, rangé par état (En cours, Aujourd’hui, Faites, puis reportées ou abandonnées). Rien ne se coche ni ne s’ouvre. Résumé sur l’accueil.
- **Réglages** : Mac relié, envoi de l'usage, avis, retrait de la liaison.
- **Avis** (lot K) : ~5 min avant une plage qui touche ce téléphone, et quand une liste à quota n'a plus que 5 min ou moins. « Touche ce téléphone » = liste « autoriser seulement », ou liste avec des `androidPackages` ; une liste qui ne bloque que des apps du Mac ne fait pas d'avis (le Mac prévient déjà). Un seul avis par plage (liste + début) et un par liste à quota et par jour. Chaque avis se coupe dans Réglages › Avis (et dans Android, canaux « Plages de blocage » et « Quotas »). La permission POST_NOTIFICATIONS (Android 13+) est demandée seulement quand on veut un avis : interrupteur des Réglages, ou carte « Être prévenu sur ce téléphone ? » d'Aujourd'hui (une fois ; « Plus tard » l'écarte). Après deux refus, le bouton ouvre les réglages des avis de l'app.
- **Widget « Aujourd'hui »** : temps d'écran du jour, prochaine plage, quota le plus bas. Il montre la dernière lecture (heure affichée) et n'ouvre jamais le réseau ; lecture d'un autre jour = pas de chiffres.

## Avis et widget : d'où viennent les données
- Le travail de fond (toutes les 15 min, WorkManager) envoie l'usage, puis lit `GET /v1/today` et `GET /v1/block-lists`. Il tourne si une liaison vit et si l'envoi d'usage, un avis ou un widget s'en sert. L'app ouverte fait la même chose à chaque lecture.
- Plage : une alarme `setAndAllowWhileIdle` à début − 5 min (pas d'alarme exacte : elle demande une permission spéciale). En veille, Android peut la décaler de quelques minutes ; une alarme arrivée après le début ne dit rien. Moins de 5 min avant : l'avis part tout de suite. Plage changée sur le Mac : l'ancienne alarme est retirée à la lecture suivante. Après un redémarrage, les alarmes reviennent à la lecture suivante.
- Quota : vu seulement aux lectures (15 min) : un quota qui passe de 6 min à 0 entre deux lectures ne fait pas d'avis.

## Règles
- Hôtes acceptés : 100.64.0.0/10 (Tailscale). Le build debug accepte aussi 127.0.0.1 et 10.0.2.2 (émulateur).
- Une seule porte réseau (`LinkGate`) : la connexion est liée au réseau VPN du téléphone (`TRANSPORT_VPN`) dont une route mène au Mac. Sans VPN, rien n'est ouvert, aucun octet ne part, et l'app dit « Tailscale est coupé ». Raison : 100.64.0.0/10 est aussi la plage CGNAT des opérateurs.
- Requêtes (journal du contrat, 2026-12-09 05:26Z) : `Host` = hôte:port du QR, `Content-Type: application/json` sur chaque POST, jamais d'`Origin`, une requête par connexion, 2 connexions ouvertes au plus pour toute l'app (le Mac en accepte 4 par adresse). Corps de 8 Ko au plus, sauf l'usage (2 Mo) : un corps trop grand ne part pas.
- Usage : 8 jours envoyés, dans la fenêtre du Mac (aujourd'hui − 62 à aujourd'hui + 1). Un 413 est réessayé une fois avec les 150 apps les plus utilisées. Un 400 (horloge du téléphone fausse) s'affiche dans Réglages.
- Pause : après « trop d'essais » (429, jusqu'à 24 h pour 5 mots de passe faux), l'attente est écrite sur chaque liste et dans le dialogue, et rien ne part avant sa fin. Relier de nouveau le téléphone l'efface.
- Demande de modification (journal 22:25Z) : `POST /v1/requests` `kind: "change"` sans `password` ; 200 = appliqué, 202 = en attente ; `GET /v1/requests/<id>` toutes les 3 s tant que « pending » ; `POST …/cancel`. 404 = le Mac ne connaît plus la demande : la liste est relue. 403 et 429 : le message du Mac est montré, avec l'attente pour un 429 (elle ne bloque pas ce qui renforce). Une demande à la fois.
- Le Mac abandonne une demande en attente après 10 s sans rien appliquer (503). L'app attend 12 s : un 503 tardif s'affiche « Le Mac n'a pas répondu à temps. Rien n'a été appliqué » et se réessaie sans risque.
- Après un 401 (appareil retiré sur le Mac) : plus d'envoi d'usage, travail périodique annulé, bouton « Relier à nouveau ».
- Jeton chiffré par une clé du Keystore Android ; pas de sauvegarde cloud ; mot de passe jamais gardé.
- Usage envoyé : contrat 1 de r59 (schéma 1). `listUsage` du jour : par liste à quota du Mac, le temps au premier plan de ses paquets Android (`androidPackages` de `GET /v1/block-lists`). Le temps d'un site dans le navigateur n'est pas compté. Le Mac compte ce téléphone une seule fois, même si Folio (adb) l'importe aussi.

## Construire (sur ci, jamais sur le Mac)
```bash
android/tools/build_on_ci.sh l1                     # testDebugUnitTest assembleDebug assembleRelease
ssh ci 'bash -s l1' < android/tools/emulator_captures.sh   # captures sur émulateur sans fenêtre
python3 android/tools/mock_mac.py                   # faux Mac (127.0.0.1:47731, code ABCDEFGH, mot de passe test123)
python3 android/tools/mock_mac.py --auto-answer accept --auto-after 8   # la demande de modification en attente est acceptée « sur le Mac » après 8 s
curl -X POST -d '{}' http://127.0.0.1:47731/__mock/change/decline       # ou répondre à la main : accept | decline | fail
```
Clé de signature : `~/.config/goalong-companion/` (hors dépôt, même clé pour toutes les versions). Sans elle, `assembleRelease` échoue (pas de release signée par la clé debug).
