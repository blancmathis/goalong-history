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
- **À faire** : plan du jour du Mac (intention, agenda, actions, agents), en lecture.
- **Réglages** : Mac relié, envoi de l'usage, retrait de la liaison.

## Règles
- Hôtes acceptés : 100.64.0.0/10 (Tailscale). Le build debug accepte aussi 127.0.0.1 et 10.0.2.2 (émulateur).
- Une seule porte réseau (`LinkGate`) : la connexion est liée au réseau VPN du téléphone (`TRANSPORT_VPN`) dont une route mène au Mac. Sans VPN, rien n'est ouvert, aucun octet ne part, et l'app dit « Tailscale est coupé ». Raison : 100.64.0.0/10 est aussi la plage CGNAT des opérateurs.
- Après un 401 (appareil retiré sur le Mac) : plus d'envoi d'usage, travail périodique annulé, bouton « Relier à nouveau ».
- Jeton chiffré par une clé du Keystore Android ; pas de sauvegarde cloud ; mot de passe jamais gardé.
- Usage envoyé : contrat 1 de r59 (schéma 1). `listUsage` reste vide : le quota commun du téléphone est compté par Folio.

## Construire (sur ci, jamais sur le Mac)
```bash
android/tools/build_on_ci.sh l1                     # testDebugUnitTest assembleDebug assembleRelease
ssh ci 'bash -s l1' < android/tools/emulator_captures.sh   # captures sur émulateur sans fenêtre
python3 android/tools/mock_mac.py                   # faux Mac (127.0.0.1:47731, code ABCDEFGH, mot de passe test123)
```
Clé de signature : `~/.config/goalong-companion/` (hors dépôt, même clé pour toutes les versions).
