# Système de vote à distance

Projet **Système et Réseaux I** — L3 Informatique, Université de Bourgogne — 2026-2027
Zenedine EL KARAFI & Mohamed Kazaliou BAH

Application en **shell / awk** permettant de créer des votes, d'y répondre et de
consulter des statistiques, avec une interface en mode texte et des documents
PDF de synthèse.

---

## 1. Prérequis

| Outil | Usage |
|---|---|
| `bash` | interpréteur de tous les scripts |
| `awk` (gawk de préférence) | décomptes, pourcentages, agrégations du journal |
| `flock` (util-linux) | verrous lecteurs / rédacteurs |
| `pdflatex` (texlive) | génération des PDF de `statvote` et `sysvote` |

Paquets LaTeX utilisés : `inputenc`, `fontenc`, `lmodern`, `geometry`,
`booktabs`, `xcolor`, `longtable`, `fancyhdr` (présents dans
`texlive-latex-base` et `texlive-latex-recommended`).

Sous Debian / Ubuntu :

```sh
sudo apt install gawk util-linux texlive-latex-base texlive-latex-recommended
```

## 2. Installation

```sh
git clone <dépôt> projet-vote
cd projet-vote
chmod +x runvote cmd/*.sh tests/jeu_de_test.sh
./runvote
```

Par défaut, les données sont stockées dans le sous-répertoire `data/` du
projet — il est créé au premier lancement et ignoré par git, ce qui rend la
remise à zéro immédiate (`rm -rf data`). Pour utiliser un répertoire **commun à
plusieurs utilisateurs** (comme prévu au cahier des charges), on crée un dépôt
partagé et on l'indique par la variable d'environnement `VOTE_HOME` :

```sh
sudo mkdir -p /srv/vote
sudo chgrp voteurs /srv/vote
sudo chmod 2775 /srv/vote          # setgid : les fichiers héritent du groupe

export VOTE_HOME=/srv/vote         # à mettre dans ~/.bashrc : surcharge data/
./runvote
```

Le bit `setgid` (`g+s`) et l'écriture groupe (`g+w`) permettent à tous les
membres du groupe de créer et de modifier les votes. L'utilisateur est identifié
par la variable `$USER`.

## 3. Utilisation

Au lancement, `runvote` affiche un **menu numéroté** : l'utilisateur choisit une
action, la commande correspondante s'exécute, puis le menu revient.

```
  Que voulez-vous faire ?

   1) Créer un vote
   2) Consulter un vote (question et propositions)
   3) Répondre à un vote
   ...
  12) Ligne de commande (vote>)
   q) Quitter

  choix> 3

  #  nom                         état       votants
  1  Langages                    ouvert      3

  Vote (numéro ou nom, vide pour annuler) : 1

  Vote n°1 — Langages
    auteur    : grey_duke
    ...
    1) Shell
    2) Awk
    3) Python

  Choix (numéros, séparés par des espaces) : 1 2
```

Le contenu du vote est affiché **avant** la saisie des numéros, et
`catvote` rappelle la réponse déjà enregistrée (« votre réponse : 2) Awk »),
ce qui évite de voter à l'aveugle et rend « modifier ma réponse » explicite.

L'entrée **12** bascule dans l'invite `vote>` : chaque ligne y est une commande,
avec arguments (`newvote`, `catvote 1`, `repvote -m 1 2`, …). `menu` ramène au
menu, `quit` quitte l'application, `aide` affiche le récapitulatif.

L'invite est aussi accessible directement, sans passer par le menu :

```sh
./runvote -s
```

Les deux modes appellent exactement les mêmes scripts `cmd/*.sh`, qui restent
utilisables seuls (`./cmd/resultvote.sh 1`).

| Commande | Rôle |
|---|---|
| `newvote` | crée un vote : nom, question, propositions, type, date de fin |
| `catvote <id\|nom>` | affiche la question et les propositions |
| `repvote [-m] <id\|nom> <choix…>` | participe ; `-m` modifie sa réponse |
| `resultvote <id\|nom>` | résultats courants sous forme d'histogramme |
| `lsvote <utilisateur\|motif>` | votes d'un auteur, ou recherche nom/question |
| `closevote <id\|nom>` | clôt un vote avant sa date de fin (auteur) |
| `editvote <id\|nom>` | modifie un vote sans réponse (auteur) |
| `rmvote <id\|nom>` | supprime un vote après confirmation (auteur) |
| `statvote <id\|nom\|utilisateur> [période]` | statistiques d'un vote ou d'un auteur (PDF) |
| `sysvote [période]` | statistiques générales du système (PDF) |

Une **période** s'écrit `JJ/MM/AAAA-JJ/MM/AAAA`. Un vote se désigne par son
identifiant numérique ou par son nom.

### Règles de saisie

* le nom d'un vote est unique, ne peut pas être un nombre (sinon
  `<idvote|nom>` serait ambigu) et se limite à `A-Z a-z 0-9 . _ -` ;
* le caractère `;` est le séparateur des fichiers de données : il est refusé
  dans les questions et les propositions ;
* les dates de fin sont saisies en `JJ/MM/AAAA` + `HH:MM` et doivent être
  futures ; elles sont stockées en secondes.

## 4. Organisation du code

```
runvote              interface en mode texte (invite, découpage, dispatch, trap SIGINT)
lib.sh               bibliothèque commune : chemins, verrous, journal, meta, dates, LaTeX
cmd/newvote.sh       création
cmd/catvote.sh       consultation
cmd/repvote.sh       participation et modification de réponse
cmd/resultvote.sh    décompte et histogramme
cmd/lsvote.sh        listes et recherche
cmd/closevote.sh     clôture
cmd/editvote.sh      modification sans réponse
cmd/rmvote.sh        suppression
cmd/statvote.sh      PDF de statistiques d'un vote ou d'un auteur
cmd/sysvote.sh       PDF de statistiques générales
tests/jeu_de_test.sh jeu de tests automatique (97 vérifications)
tests/demo_multi.sh  scénario de démonstration multi-votants
```

Chaque commande est un processus indépendant qui charge `lib.sh`, prend le
verrou adapté, agit, le rend, puis écrit une ligne de journal. `runvote` ne
fait que lire une ligne et lancer le script correspondant : ajouter une
commande revient à ajouter un fichier dans `cmd/` et une entrée dans le `case`.

## 5. Format des données

```
$VOTE_HOME/
├── index            id;nom                (un vote par ligne)
├── next_id          prochain identifiant
├── log              date;utilisateur;commande;vote
├── .lock            verrou utilisé par flock
├── rapports/        PDF (et source .tex) produits par statvote / sysvote
└── <id>/
    ├── meta         auteur=…, question=…, creation=…, fin=…, type=…, etat=…
    ├── propositions une proposition par ligne
    └── reponses     utilisateur;1,3     (choix multiples séparés par des virgules)
```

Chaque vote possède son propre répertoire : une réponse ne modifie que les
fichiers de ce vote, ce qui limite les conflits entre votes différents.

* `type` vaut `unique` ou `multiple` ;
* `etat` vaut `ouvert` ou `ferme` (clôture anticipée) ; un vote dont la date
  de fin est dépassée est dit *terminé* sans que `meta` soit modifié ;
* les dates (`creation`, `fin`) sont des secondes epoch, ce qui rend immédiat
  le test « la date de fin est-elle dépassée ? ».

## 6. Concurrence

Un seul verrou, porté par `.lock` et le descripteur 9, protège le dépôt :

* **exclusif** (`flock -x`) pour toute modification : création (identifiant et
  unicité du nom), réponse, modification de réponse, clôture, édition,
  suppression, écriture du journal ;
* **partagé** (`flock -s`) pour les lectures : `catvote`, `lsvote`,
  `resultvote`, `statvote`, `sysvote`.

Les séquences « vérifier puis écrire » (par exemple *le votant a-t-il déjà
répondu ?*) sont entièrement dans la section critique, sinon deux réponses
simultanées pourraient se perdre ou un même utilisateur pourrait voter deux
fois. Les fichiers réécrits (`meta`, `reponses`) le sont via un fichier
temporaire puis `mv`, afin qu'un lecteur ne voie jamais un fichier tronqué.

`newvote` installe un `trap` sur `SIGINT`/`SIGTERM` : un `Ctrl-C` pendant la
saisie supprime le répertoire à moitié créé. `runvote` ignore `SIGINT` pendant
l'exécution d'une commande, de sorte qu'un `Ctrl-C` n'interrompt que la
commande en cours, pas l'application.

## 7. Journal d'activité (fonctionnalité supplémentaire)

Toutes les commandes ajoutent une ligne `date;utilisateur;commande;vote` dans
`log`. Le journal :

* trace les créations, réponses, modifications et suppressions ;
* permet à `sysvote` de compter les **votes supprimés**, dont les fichiers
  n'existent plus ;
* fournit l'activité par jour et par utilisateur dans les PDF.

## 8. Tests

```sh
tests/jeu_de_test.sh        # bilan + code de retour
tests/jeu_de_test.sh -v     # affiche chaque commande exécutée
```

Le jeu de tests couvre la création (unicité du nom, refus d'un nom numérique,
refus du `;`, date passée), la consultation, la participation (doublon, `-m`,
choix hors bornes, choix multiple sur vote unique), la modification, la
clôture, la suppression, les listes, les pourcentages, les PDF, le journal, la
concurrence (8 réponses simultanées, 5 créations simultanées) et l'interface.

Les tests écrivent dans `.test/` et ne touchent pas aux données réelles.

## 9. Démonstration : plusieurs votants

L'identité d'un votant est `$USER`. Pour faire voter plusieurs personnes sur
une même machine (démonstration en salle), on change cette variable le temps
d'une commande :

```sh
USER=alice ./cmd/repvote.sh 1 1
USER=bob   ./cmd/repvote.sh 1 2
USER=alice ./cmd/repvote.sh 1 3        # refusé : a déjà répondu
USER=alice ./cmd/repvote.sh -m 1 3     # accepté : modification
```

Chaque votant peut aussi lancer l'interface complète avec son identité :

```sh
USER=alice ./runvote
```

`$USER` n'est qu'une convention d'identité, pas une authentification : elle
peut être changée par l'utilisateur. C'est la limite assumée au pré-rapport ;
pour un vrai partage, on utilise un dépôt commun de groupe (section 2) où
chaque personne a son compte Unix.

Le scénario complet est automatisé :

```sh
tests/demo_multi.sh            # 5 votants, résultats, refus du double vote,
                               # modification, PDF de statistiques
tests/demo_multi.sh -n 12      # avec 12 votants
```

Il travaille dans un dépôt jetable (`.test/demo-multi`) et ne touche pas à
`data/`.

## 10. Limites connues

* L'identité repose sur `$USER` : la variable peut être modifiée, et les
  fichiers du groupe sont modifiables à la main. Une authentification réelle
  sort du cadre du module.
* Le verrou est global au dépôt : une saisie interactive longue (par exemple
  `editvote`) bloque brièvement les autres commandes. Les valeurs sont saisies
  avant la prise du verrou, ce qui limite la durée de la section critique, mais
  ne la supprime pas.
* `statvote` avec une période applique le filtre à la date de création des
  votes et aux actions du journal ; les réponses ne portent pas d'horodatage
  propre (format `utilisateur;choix` imposé par le cahier des charges).
* Aucun cloisonnement entre utilisateurs au niveau du système de fichiers :
  c'est le groupe Unix qui fait foi.
