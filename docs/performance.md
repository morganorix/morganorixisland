# Observation et performance

Relevés de mémoire et de processeur du menu, méthode pour les refaire, et ce qu'on en a tiré.
Ce fichier contient des mesures datées : en ajouter de nouvelles en dessous, sans effacer les anciennes.

## Comment mesurer

- **Mémoire d'un processus** : `/proc/<pid>/smaps_rollup`.
  - « total » = ligne `Rss`, c'est-à-dire toute la mémoire réellement occupée, bibliothèques comprises.
  - « anon » = ligne `Anonymous`, c'est-à-dire la mémoire propre au processus (tas, état), hors fichiers partagés.
- **Menu réel** : c'est le processus lancé avec `--answer-as menu`. Vérifier son réglage dans `/proc/<pid>/environ`, ligne `GLIBC_TUNABLES`.
- **Copie hors écran (mode film)** : `pleamar --scene menu.plm --answer-as filmtest --film <dossier> --fps 1 --seconds 100000`.
  - Le moteur dessine dans un dossier au lieu de l'écran ; rien n'apparaît, le menu réel n'est pas dérangé.
  - Lancer depuis une copie du menu où les appels système sont neutralisés, avec un `XDG_DATA_HOME` à part.
  - Mesurer 20 s après le lancement, puis arrêter le processus.
  - Le mode film tourne sur une horloge virtuelle, plus vite que le temps réel : avec `--seconds 25`, le processus est déjà terminé à 18 s. D'où `--seconds 100000`.
- **Mémoire de la scène compilée** : `scene-memory menu.plm` (exemple `scene-memory` du dépôt de pleamar).
  - Il donne le tas Rust occupé après lecture de la scène, classé par taille de bloc.
  - Pour le compiler : `nice -n 19 cargo build --release -j 2 --example scene-memory` dans `upstream/`, quelques minutes. C'est un outil fourni par le moteur, sans aucun patch.
- **Coût d'une page** : sur une copie, remplacer la page par une page vide (`page x "…" { column pg_x { at: 0, 0 } }`), puis comparer avec la scène entière le nombre d'instructions (`pleamar --check`) et le tas (`scene-memory`).
- **Allocateur** (la partie de la bibliothèque C, glibc, qui distribue la mémoire) : `malloc_info` et `malloc_trim(0)` appelés dans le processus par `gdb`, qui demande `sudo` et que l'utilisateur lance lui-même.
- **Batterie** : vérifier `/sys/class/power_supply/BAT0/capacity` avant toute série de mesures. En dessous de 20 % hors secteur, rien en parallèle, et tout sous `nice -n 19`.

## Relevés du 2026-11-16 (moteur 0.8.0-exp.22, 13 385 instructions)

### Pourquoi la mémoire montait

Le menu réel, lancé à la main sans réglage, est passé de 179,5 à 165,9 Mo après `malloc_trim(0)` (anon : 118,3 → 104,5 Mo).

L'allocateur gardait alors 122,3 Mo, dont environ 52 Mo réellement utilisés. Les 68,6 Mo libres étaient répartis en 69 826 morceaux, que l'allocateur ne pouvait pas rendre au système : ce sont des trous entre des blocs encore utilisés. On appelle cela la **fragmentation**. Ces morceaux étaient en majorité dans deux des 8 zones de l'allocateur (les « arènes ») :

| Arène | Taille | Dont libre |
|---|---|---|
| 1 | 56,8 Mo | 33 Mo |
| 3 | 28,7 Mo | 10,7 Mo |

Le moteur appelle déjà `malloc_trim(0)` 3 s après chaque chargement et chaque rechargement de la scène (`upstream/src/platform/mod.rs:1395`).

### Réglage de l'allocateur (copie vt, à l'écran)

Les mesures ont suivi le même parcours à chaque fois :
- départ ;
- visite de 17 pages ;
- trois rechargements de la scène.

Le rechargement se produit à chaque sauvegarde d'un fichier, donc seulement pendant le développement.

| Réglage `GLIBC_TUNABLES` | Départ | Pages parcourues | Rechargement 1 | Rechargement 3 |
|---|---|---|---|---|
| aucun | 110,0 Mo | 121,3 Mo | 142,3 Mo | 151,0 Mo |
| aucun (2ᵉ essai) | 109,2 Mo | 120,9 Mo | 141,5 Mo | 149,0 Mo |
| `arena_max=2` | 110,0 Mo | 120,0 Mo | 137,9 Mo | 136,3 Mo |
| `arena_max=2`, seuils `mmap`/`trim` à 128 Ko | 105,0 Mo | 116,3 Mo | 134,1 Mo | 139,7 Mo |
| **`arena_max=1`** | 105,9 Mo | 117,9 Mo | 125,9 Mo | **130,3 Mo** |

Processeur sur 30 s, panneau ouvert : sans réglage, 8 340 puis 7 330 ms ; avec `arena_max=1`, 8 360 puis 7 480 ms. Aucune différence.

### Menu réel

| Réglage | Moment | Total | Anon |
|---|---|---|---|
| `arena_max=2` (celui de `hyprland.lua:72`) | départ, après 1 min | 118,4 Mo | 58,7 Mo |
| `arena_max=2` | après usage, 26 min plus tard | 147,7 Mo | 87,8 Mo |
| `arena_max=1` (lancé à la main à 16:54) | départ | 104,5 Mo | 48,7 Mo |
| `arena_max=1` | 17:28, après 34 min | 117,9 Mo | 57,2 Mo |

`arena_max=1` n'est pas encore permanent : `hyprland.lua` garde `arena_max=2`.

### Répartition au démarrage (copie vt en mode film, `arena_max=1`)

| Scène | Total | Anon |
|---|---|---|
| Scène vide : moteur et bibliothèques graphiques, le plancher | 76,7 Mo | 23,9 Mo |
| Menu complet (2 essais) | 112,8 et 113,9 Mo | 57,6 et 58,7 Mo |
| Sans la logique Luau (2 essais) | 105,9 et 109,2 Mo | 52,4 et 55,7 Mo |
| Seulement la police Quicksand, sans Lato, Josefin ni Raleway | 113,1 et 114,3 Mo | 57,8 et 59,3 Mo |
| Sans les pages Wifi, Bluetooth et Applis par défaut (−4 567 instructions) | 108,8 et 108,6 Mo | 53,6 et 53,3 Mo |

À retenir :
- Le menu ajoute environ 35 Mo au plancher du moteur.
- **Une instruction de scène coûte environ 1 Ko**, soit 13 à 14 Mo pour toute la scène.
- La logique Luau coûte environ 5 Mo (mesure bruitée, entre 3 et 7 Mo).
- Les polices ne coûtent rien de mesurable.
- Il reste environ 15 Mo qui ne sont pas attribués (non vérifié). Ce sont peut-être l'état des animations, la mémoire des textes déjà dessinés ou les images de la fenêtre.
- La scène compilée seule occupe 14,6 Mo de tas : 1 145 octets par instruction, en majorité des blocs de 32 octets (78 657 blocs) et des blocs de 4 Ko et plus (103 blocs, 7,8 Mo).

### Coût de chaque page (page vidée sur une copie)

| Page | Instructions | Tas de la scène |
|---|---|---|
| Bluetooth | 1 946 | 1,7 Mo |
| Vpn | 1 708 | 1,4 Mo |
| Wifi | 1 378 | 1,2 Mo |
| DefaultApps | 1 243 | 1,3 Mo |
| Device | 770 | 0,8 Mo |
| Sound | 733 | 0,7 Mo |
| Root | 544 | 0,6 Mo |
| Notifications | 436 | 0,4 Mo |
| Battery | 399 | 0,4 Mo |
| Fonts | 377 | 0,4 Mo |
| Settings | 242 | 0,3 Mo |
| Language | 225 | 0,2 Mo |
| Idle | 197 | 0,2 Mo |
| Search | 146 | 0,1 Mo |
| NightLight | 138 | 0,1 Mo |
| Display | 67 | 0,0 Mo |
| Bar (barre, hors pages) | 110 | non mesuré |
| Toast (hors pages) | 52 | non mesuré |

Apps, Tools, Keyboard et WifiNetwork n'ont pas été mesurées : une fois vidées, la scène ne compilait plus (noms requis ailleurs) et n'a pas pu être réparée automatiquement.

D'où vient le poids :
- **Bluetooth, Vpn, Wifi** : chaque liste prépare ses 4 cartes au chargement, même vides (`max 4` de `wifiSaved`, `wifiNear`, `vpns`, `routes`, `bluetoothSaved`, `bluetoothNear`). Le Bluetooth et le VPN y ajoutent leur schéma de liaisons, avec une ligne par carte.
- **DefaultApps** : 8 listes de choix de 8 lignes, soit 64 `SelectItem` préparés d'avance (`model defs max 8 { … list options max 8 }`), alors qu'une seule liste est ouverte à la fois.

### Limites connues

- Le moteur déplie toute la scène au chargement. `include … while` endort une page sans libérer sa mémoire (`upstream/docs/design-deferred-include.md`, § 9). Le déchargement est prévu en phase 2, non commencée.
- Chaque rechargement de la scène laisse quelques Mo, même avec `arena_max=1`. Cela n'arrive qu'en développement : il suffit de relancer le menu après une séance de travail.

### Plafond du chargement à la demande (copie vt en mode film, `arena_max=1`)

Question posée : combien rapporterait un moteur qui ne construit une page qu'à son ouverture et la libère à sa fermeture (phase 2 de `include … while`, pleamar#153) ?

Pour le savoir, on vide sur une copie les 16 pages mesurables. Cela retire 10 549 instructions : il en reste 2 836 sur 13 385. Les deux essais :

| Scène | Total | Anon |
|---|---|---|
| Menu complet (2 essais) | 110,8 et 113,9 Mo | 55,6 et 58,7 Mo |
| 16 pages vidées (2 essais) | 96,1 et 96,5 Mo | 41,0 et 41,1 Mo |

Le gain au repos serait donc **de 15 à 17 Mo**, peut-être 2 Mo de plus avec Apps, Tools, Keyboard et WifiNetwork, qui n'ont pas été mesurées. C'est un plafond : il suppose que toutes les pages sont libérées quand le panneau est fermé.

Ces mesures ont été envoyées à l'auteur du moteur le 2026-11-16 : https://github.com/k4ditano/pleamar/issues/153#issuecomment-6922832756. Décision : pas de patch du moteur, on attend la phase 2 chez lui.
