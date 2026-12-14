# Déploiement local automatique — 2026-10-11

Depuis le 14 décembre 2026, la publication nécessite une demande explicite sur `main`.
Le programme d’installation de l’ancien agent est désactivé. Ne charger aucun agent launchd pour publier.
Voir [la procédure de publication](RELEASING.md).

Pour une mesure sans publication, le contrôleur accepte `--build-only --run-id ID`.
La voie manuelle du Mac exige `--publish SHA` avec le commit complet de `origin/main`.
Une ancienne invocation périodique sans cette option s’arrête avant toute opération.

Le verrou est acquis avant fetch/checkouts et transmis aux processus lancés. Les scratchs release arm64/x86_64 et debug tests sont distincts, avec un budget 4+4+4. La clé de cache comprend Swift/SDK, les dépendances épinglées, scripts et flags. Un plist CLI immuable par hash change les arguments du linker quand version/build changent. Aucun token ni clé privée ne va dans le cache.

Avant publication, les gates `build-test-package`, `verify`, `native-sharing` doivent être réussies dans les workflows officiels, pour l’arbre Git exact de main ou celui de la PR fusionnée. Une gate absente, un arbre différent ou un main dépassé bloque le déploiement. La version part du feed Ed25519 authentifié et de son inventaire attesté ; le build garde la formule du resolver et le run ID de la gate qualité. Une compilation locale par tranche et une suite Swift locale restent exécutées. Les résultats UI hébergés du même arbre évitent une nouvelle exécution sur le Mac propriétaire.

Le Mac vérifie la signature certificate/team/DR épinglée, les architectures, le bundle et les versions CLI, puis remet le ZIP par `publish_local_release.sh --confirm-main SHA --dist ... --publish`. La voie presigned exige toujours le SHA exact de main et le hash fourni. GitHub vérifie indépendamment les gates et l’archive, conserve le ZIP signé byte-for-byte, crée le DMG avec hdiutil, signe le feed Ed25519 et atteste les octets finaux. Les clés de mise à jour restent uniquement dans GitHub.

La disponibilité atomique n’est pas promise : le remplacement GitHub `--clobber` conserve le comportement actuel d’échec fermé. Aucun service payant, aucune modification de trust anchor, de designated requirement ou de provenance n’est requis.

Les chronos locaux sont dans `runs/<date>-<sha>/timings.json`, avec un log complet par étape et `publisher-jobs.json`. L’agent attend la fin de « Publish authenticated feed last », pas la génération des deltas ; il vérifie la provenance de l’inventaire final immuable pour le SHA exact, télécharge l’URL ZIP publique immuable pendant la publication rolling, puis `verify_published_update.sh` exige que le feed signé désigne exactement cette URL et authentifie taille/signatures/bytes en comparaison avec le hash attesté. Le téléchargement n’est pas répété. Un ancien feed signé servi par le cache est relu à la même URL (20 tentatives espacées de 2 s) ; un feed invalide ou plus récent est refusé immédiatement. Le temps fusion→vérification inclut détection, file d’attente, transfert et vérification publique.
