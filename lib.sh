#!/bin/bash
# =============================================================================
#  lib.sh - bibliothèque commune du système de vote à distance
#  Projet Système et Réseaux I - L3 Informatique - 2026-2027
#
#  Fichier chargé (source) par runvote et par chaque commande de cmd/.
#  Il ne produit aucune sortie lorsqu'il est chargé.
#
#  Contenu :
#    1. configuration des chemins et initialisation du dépôt partagé
#    2. messages et couleurs
#    3. verrouillage lecteurs / rédacteurs (flock)
#    4. journal d'activité
#    5. résolution d'un vote (identifiant ou nom) et accès aux meta
#    6. contrôles d'état et de droits
#    7. utilitaires : saisie, dates, échappement LaTeX
# =============================================================================

# -----------------------------------------------------------------------------
# 1. Configuration
# -----------------------------------------------------------------------------
# Le dépôt est un répertoire commun accessible en écriture à un groupe
# d'utilisateurs (voir README : chgrp + chmod g+rws). Par défaut il s'agit du
# sous-répertoire data/ du projet (ignoré par git) ; la variable d'environnement
# VOTE_HOME permet d'en désigner un autre, par exemple un dépôt partagé.
PROJECT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VOTE_HOME=${VOTE_HOME:-$PROJECT_ROOT/data}
INDEX=$VOTE_HOME/index          # (id;nom) : source de vérité des noms
NEXTID_FILE=$VOTE_HOME/next_id  # prochain identifiant à distribuer
LOGFILE=$VOTE_HOME/log          # (date;user;cmd;vote)
LOCKFILE=$VOTE_HOME/.lock       # verrou unique du dépôt
PDFDIR=$VOTE_HOME/rapports      # documents PDF produits par statvote/sysvote

# L'utilisateur est identifié par $USER (voir pré-rapport), avec un repli
# raisonnable si la variable n'est pas définie (cron, script de test...).
VOTER=${USER:-$(id -un 2>/dev/null || echo inconnu)}

# Les fichiers créés (meta, reponses, journal, verrou) doivent rester
# modifiables par le groupe : sans umask 002, un fichier serait créé en 644 et
# les autres membres du groupe ne pourraient plus écrire dedans (un votant ne
# pourrait pas répondre à un vote créé par quelqu'un d'autre).
umask 0002

# -----------------------------------------------------------------------------
# 2. Messages et couleurs
# -----------------------------------------------------------------------------
# Les couleurs ne sont émises que si la sortie est un terminal : les fichiers
# produits (LaTeX, journaux) restent ainsi propres.
if [ -t 1 ]; then
    C_B=$'\033[1m' C_D=$'\033[2m' C_R=$'\033[31m' C_V=$'\033[32m'
    C_J=$'\033[33m' C_C=$'\033[36m' C_0=$'\033[0m'
else
    C_B= C_D= C_R= C_V= C_J= C_C= C_0=
fi

msg()  { printf '%s\n' "$*"; }
info() { printf '%s%s%s\n' "$C_C" "$*" "$C_0"; }
warn() { printf '%sattention : %s%s\n' "$C_J" "$*" "$C_0" >&2; }
err()  { printf '%serreur : %s%s\n' "$C_R" "$*" "$C_0" >&2; }
die()  { err "$@"; exit 1; }
ok()   { printf '%s%s%s\n' "$C_V" "$*" "$C_0"; }

# -----------------------------------------------------------------------------
# 3. Initialisation du dépôt
# -----------------------------------------------------------------------------
# Idempotent : appelé au démarrage de runvote et par chaque commande, de sorte
# qu'une commande reste utilisable même lancée directement (tests).
vote_init() {
    if [ ! -d "$VOTE_HOME" ]; then
        mkdir -p "$VOTE_HOME" 2>/dev/null ||
            die "impossible de créer le dépôt $VOTE_HOME"
        # bit setgid + écriture groupe : répertoire partagé entre utilisateurs
        chmod 2775 "$VOTE_HOME" 2>/dev/null || true
    fi
    mkdir -p "$PDFDIR" 2>/dev/null || die "impossible de créer $PDFDIR"
    [ -e "$INDEX" ]      || : > "$INDEX"
    [ -e "$LOGFILE" ]    || : > "$LOGFILE"
    [ -s "$NEXTID_FILE" ] || printf '1\n' > "$NEXTID_FILE"
    [ -e "$LOCKFILE" ]   || : > "$LOCKFILE"
}

# -----------------------------------------------------------------------------
# 4. Verrouillage (lecteurs / rédacteurs)
# -----------------------------------------------------------------------------
# Un seul verrou pour tout le dépôt, porté par le descripteur 9 et le fichier
# .lock. Les commandes qui modifient prennent un verrou exclusif (flock -x),
# celles qui ne font que lire un verrou partagé (flock -s) : plusieurs lectures
# peuvent alors se dérouler en parallèle, mais aucune pendant une écriture.
_LOCK=0

lock_ex() {
    exec 9>>"$LOCKFILE" || die "verrou inaccessible ($LOCKFILE)"
    flock -x 9 || die "impossible d'obtenir le verrou exclusif"
    _LOCK=1
}

lock_sh() {
    exec 9>>"$LOCKFILE" || die "verrou inaccessible ($LOCKFILE)"
    flock -s 9 || die "impossible d'obtenir le verrou partagé"
    _LOCK=1
}

unlock() {
    [ "$_LOCK" = 1 ] || return 0
    flock -u 9 2>/dev/null || true
    exec 9>&-
    _LOCK=0
}

# -----------------------------------------------------------------------------
# 5. Journal d'activité (fonctionnalité supplémentaire, cf. pré-rapport §5)
# -----------------------------------------------------------------------------
# Format : date;utilisateur;commande;vote
#   - date  : secondes epoch (même convention que les dates des votes)
#   - vote  : identifiant du vote concerné, ou "-" si sans objet
# L'écriture est une section critique. journal() fonctionne dans les deux cas :
#   - appelé hors verrou : il prend puis rend le verrou exclusif (descripteur 8) ;
#   - appelé sous verrou : il écrit directement (on est déjà en section critique).
# On n'ouvre jamais un second verrou exclusif sur un fichier déjà verrouillé par
# le même processus : flock raisonne par description de fichier, ce serait un
# interblocage.
_journal_append() {
    printf '%s;%s;%s;%s\n' "$(date +%s)" "$VOTER" "$1" "${2:--}" >>"$LOGFILE"
}

journal() {
    if [ "$_LOCK" = 1 ]; then
        _journal_append "$@"
        return 0
    fi
    exec 8>>"$LOCKFILE" || return 0
    if flock -x 8; then
        _journal_append "$@"
        flock -u 8
    fi
    exec 8>&-
}

# -----------------------------------------------------------------------------
# 6. Accès aux votes
# -----------------------------------------------------------------------------
# Un vote est désigné par son identifiant (numérique) ou par son nom (non
# numérique, unique). resolve_vote() positionne VOTE_ID et VOTE_DIR.
vote_dir()  { printf '%s/%s\n' "$VOTE_HOME" "$1"; }
vote_meta() { printf '%s/%s/meta\n' "$VOTE_HOME" "$1"; }

vote_id_by_name() { # $1 nom -> id (vide si absent)
    awk -F';' -v n="$1" '$2==n { print $1; exit }' "$INDEX" 2>/dev/null
}

vote_name() { # $1 id -> nom (vide si absent)
    awk -F';' -v i="$1" '$1==i { print $2; exit }' "$INDEX" 2>/dev/null
}

# Vrai si l'identifiant correspond à un vote existant (répertoire + meta).
vote_existe() { [ -n "${1:-}" ] && [ -f "$(vote_meta "$1")" ]; }

resolve_vote() { # $1 = identifiant ou nom ; positionne VOTE_ID et VOTE_DIR
    local ref=${1:-} id
    [ -n "$ref" ] || die "aucun vote indiqué (identifiant ou nom attendu)"

    case $ref in
        *[!0-9]*) id=$(vote_id_by_name "$ref") ;;   # contient autre chose que des chiffres : nom
        *)        id=$ref ;;                        # purement numérique : identifiant
    esac

    if [ -z "$id" ] || ! vote_existe "$id"; then
        die "aucun vote ne correspond à « $ref »"
    fi
    VOTE_ID=$id
    VOTE_DIR=$(vote_dir "$id")
}

# Lecture d'un champ meta. Le meta est un fichier clé=valeur, une par ligne ;
# la valeur peut contenir des '=', d'où la découpe sur le premier '='.
meta_get() { # $1 fichier, $2 clé
    [ -f "$1" ] || return 1
    awk -v k="$2" 'index($0, k"=") == 1 { print substr($0, length(k) + 2); exit }' "$1"
}

# Écriture d'un champ meta (remplace la ligne existante, l'ajoute si absente).
# À n'appeler que sous verrou exclusif : le fichier est remplacé via un fichier
# temporaire puis un mv, pour qu'un lecteur ne voie jamais un meta tronqué.
meta_set() { # $1 fichier, $2 clé, $3 valeur
    local f=$1 k=$2 tmp
    [ -f "$f" ] || return 1
    tmp=$(mktemp "$f.XXXXXX" 2>/dev/null) || return 1
    if ! KEY=$k VAL=$3 awk '
            BEGIN { k = ENVIRON["KEY"]; v = ENVIRON["VAL"] }
            index($0, k"=") == 1 { print k"="v; done = 1; next }
            { print }
            END { if (!done) print k"="v }
        ' "$f" >"$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$f"
}

# Création d'un meta complet, dans un ordre de champs stable et lisible.
meta_ecrire() { # $1 fichier, $2 auteur, $3 question, $4 création, $5 fin, $6 type, $7 état
    {
        printf 'auteur=%s\n'   "$2"
        printf 'question=%s\n' "$3"
        printf 'creation=%s\n' "$4"
        printf 'fin=%s\n'      "$5"
        printf 'type=%s\n'     "$6"
        printf 'etat=%s\n'     "$7"
    } >"$1"
}

# Distribution d'un nouvel identifiant. À n'appeler que sous verrou exclusif.
alloc_vote_id() {
    local id
    id=$(head -n 1 "$NEXTID_FILE" 2>/dev/null)
    [ -n "$id" ] || id=1
    printf '%s\n' "$((id + 1))" >"$NEXTID_FILE"
    printf '%s\n' "$id"
}

# Retire un vote de l'index (le répertoire est supprimé par l'appelant).
index_retirer() { # $1 id
    local tmp
    tmp=$(mktemp "$INDEX.XXXXXX" 2>/dev/null) || return 1
    awk -F';' -v i="$1" '$1 != i' "$INDEX" >"$tmp" && mv -f "$tmp" "$INDEX"
}

# Comptage des votants (une ligne par votant dans reponses).
nb_votants() { # $1 répertoire du vote
    [ -s "$1/reponses" ] || { printf '0\n'; return 0; }
    awk 'NF' "$1/reponses" | wc -l | tr -d ' '
}

# -----------------------------------------------------------------------------
# 7. État et droits
# -----------------------------------------------------------------------------
# ouvert  : participation possible
# ferme   : clos par l'auteur avant la date de fin
# termine : date de fin dépassée
vote_etat() { # $1 répertoire du vote
    local etat fin
    etat=$(meta_get "$1/meta" etat)
    fin=$(meta_get "$1/meta" fin)
    if [ "$etat" = ferme ]; then
        printf 'ferme\n'
    elif [ -n "$fin" ] && [ "$fin" -gt 0 ] 2>/dev/null && [ "$(date +%s)" -ge "$fin" ]; then
        printf 'termine\n'
    else
        printf 'ouvert\n'
    fi
}

# Libellé humain de l'état, pour les affichages.
etat_libelle() { # $1 état
    case $1 in
        ouvert)  printf 'ouvert' ;;
        ferme)   printf 'clos par l auteur' ;;
        termine) printf 'terminé (date dépassée)' ;;
        *)       printf '%s' "$1" ;;
    esac
}

# Refuse la participation si le vote n'est plus ouvert.
require_ouvert() { # $1 répertoire, $2 nom affiché
    local e
    e=$(vote_etat "$1")
    case $e in
        ferme)
            err "le vote « $2 » a été clos par son auteur : participation impossible."
            return 1 ;;
        termine)
            err "le vote « $2 » est terminé depuis le $(fmt_date "$(meta_get "$1/meta" fin)") : participation impossible."
            return 1 ;;
    esac
    return 0
}

# Refuse toute modification réservée à l'auteur.
require_auteur() { # $1 répertoire
    local a
    a=$(meta_get "$1/meta" auteur)
    if [ "$a" != "$VOTER" ]; then
        err "action réservée à l'auteur du vote (« $a »)."
        return 1
    fi
    return 0
}

a_des_reponses() { [ -s "$1/reponses" ]; }

# -----------------------------------------------------------------------------
# 8. Saisies
# -----------------------------------------------------------------------------
# Les invites sont écrites sur la sortie d'erreur et les réponses lues sur
# l'entrée standard : l'interface reste interactive au clavier, tout en restant
# scriptable (printf 'a\nb\n' | newvote.sh) pour les jeux de tests.
ask() { # $1 invite, $2 nom de variable à positionner
    local _rep
    printf '%s' "$1" >&2
    IFS= read -r _rep || return 1
    printf -v "$2" '%s' "$_rep"
    return 0
}

confirm() { # $1 question -> 0 si oui
    local _rep
    printf '%s [o/N] ' "$1" >&2
    IFS= read -r _rep || return 1
    case $_rep in
        o | O | oui | OUI | y | Y | yes) return 0 ;;
    esac
    return 1
}

# Un nom de vote doit être utilisable comme argument de commande : pas d'espace
# ni de ';' (séparateur des fichiers), et pas purement numérique, sinon on ne
# saurait pas si <idvote|nom> désigne un identifiant ou un nom.
valid_name() { # $1 nom
    local n=${1:-}
    [ -n "$n" ] || return 1
    [ ${#n} -le 40 ] || return 1
    case $n in
        *[!A-Za-z0-9._-]*) return 1 ;;
        *[0-9]*) : ;;          # peut contenir des chiffres...
    esac
    case $n in
        *[!0-9]*) return 0 ;;  # ...mais pas être entièrement numérique
        *) return 1 ;;
    esac
}

# Refuse le séparateur ';' dans un texte libre (question, proposition).
sans_point_virgule() { # $1 texte
    case ${1:-} in
        *';'*) return 1 ;;
    esac
    return 0
}

# -----------------------------------------------------------------------------
# 9. Dates
# -----------------------------------------------------------------------------
# Les dates sont stockées en secondes epoch (cf. pré-rapport §4), ce qui rend
# trivial le test « la date de fin est-elle dépassée ? » et le filtrage par
# période. Les saisies et les affichages restent au format français.
to_epoch() { # $1 JJ/MM/AAAA, $2 HH:MM -> epoch sur stdout, échec sinon
    local d=${1:-} h=${2:-00:00} j m a hh mm t
    [[ $d =~ ^([0-9]{1,2})/([0-9]{1,2})/([0-9]{4})$ ]] || return 1
    j=${BASH_REMATCH[1]}; m=${BASH_REMATCH[2]}; a=${BASH_REMATCH[3]}
    [[ $h =~ ^([0-9]{1,2}):([0-9]{2})$ ]] || return 1
    hh=${BASH_REMATCH[1]}; mm=${BASH_REMATCH[2]}
    [ "$m" -ge 1 ] && [ "$m" -le 12 ] || return 1
    [ "$j" -ge 1 ] && [ "$j" -le 31 ] || return 1
    [ "$hh" -le 23 ] && [ "$mm" -le 59 ] || return 1

    t=$(date -d "$(printf '%04d-%02d-%02d %02d:%02d' "$a" "$m" "$j" "$hh" "$mm")" +%s 2>/dev/null) || return 1

    # aller-retour : rejette les dates inexistantes (31/02 par exemple)
    [ "$(date -d "@$t" '+%d/%m/%Y %H:%M' 2>/dev/null)" = \
      "$(printf '%02d/%02d/%04d %02d:%02d' "$j" "$m" "$a" "$hh" "$mm")" ] || return 1
    printf '%s\n' "$t"
}

# Saisie d'une date de fin : JJ/MM/AAAA puis HH:MM, avec valeur par défaut.
# Codes de retour : 0 = date acceptée, 1 = date invalide (on peut réessayer),
# 2 = fin de l'entrée standard (l'appelant doit abandonner).
ask_fin() { # $1 nom de variable recevant l'epoch
    local jj hh t def_j def_h
    def_j=$(date -d '+7 days' '+%d/%m/%Y')
    def_h=18:00
    ask "Date de fin (JJ/MM/AAAA) [$def_j] : " jj || return 2
    [ -n "$jj" ] || jj=$def_j
    ask "Heure de fin (HH:MM) [$def_h] : " hh || return 2
    [ -n "$hh" ] || hh=$def_h
    t=$(to_epoch "$jj" "$hh") || { err "date invalide : « $jj $hh »"; return 1; }
    if [ "$t" -le "$(date +%s)" ]; then
        err "la date de fin doit être postérieure à maintenant."
        return 1
    fi
    printf -v "$1" '%s' "$t"
    return 0
}

fmt_date() { # $1 epoch -> JJ/MM/AAAA à HH:MM
    [ -n "${1:-}" ] || { printf '?'; return 0; }
    date -d "@$1" '+%d/%m/%Y à %H:%M' 2>/dev/null || printf '?'
}

fmt_jour() { # $1 epoch -> JJ/MM/AAAA
    [ -n "${1:-}" ] || { printf '?'; return 0; }
    date -d "@$1" '+%d/%m/%Y' 2>/dev/null || printf '?'
}

# Filtre de période JJ/MM/AAAA-JJ/MM/AAAA -> affiche "debut fin" sur stdout.
parse_periode() { # $1 période, -> "debut fin" ou échec
    local p=${1:-} d1 d2
    [[ $p =~ ^([0-9]{1,2}/[0-9]{1,2}/[0-9]{4})-([0-9]{1,2}/[0-9]{1,2}/[0-9]{4})$ ]] || return 1
    d1=$(to_epoch "${BASH_REMATCH[1]}" 00:00) || return 1
    d2=$(to_epoch "${BASH_REMATCH[2]}" 23:59) || return 1
    [ "$d1" -le "$d2" ] || return 1
    printf '%s %s\n' "$d1" "$d2"
}

# -----------------------------------------------------------------------------
# 10. Échappement LaTeX
# -----------------------------------------------------------------------------
# La question et les propositions sont saisies librement : on neutralise les
# caractères actifs de LaTeX avant de les injecter dans le document produit par
# statvote/sysvote. Traitement octet par octet pour ne pas casser l'UTF-8.
latex_escape() {
    TXT=${1:-} awk 'BEGIN {
        s = ENVIRON["TXT"]; out = ""; n = length(s)
        for (i = 1; i <= n; i++) {
            c = substr(s, i, 1)
            if      (c == "\\") out = out "\\textbackslash{}"
            else if (c == "&" || c == "%" || c == "$" || c == "#" || c == "_") out = out "\\" c
            else if (c == "{") out = out "\\{"
            else if (c == "}") out = out "\\}"
            else if (c == "~") out = out "\\textasciitilde{}"
            else if (c == "^") out = out "\\textasciicircum{}"
            else out = out c
        }
        print out
    }'
}

# Texte d'une ligne LaTeX : échappement + passage à la ligne autorisé.
latex_ligne() { latex_escape "${1:-}"; }

# -----------------------------------------------------------------------------
# 11. Génération de documents PDF (statvote / sysvote)
# -----------------------------------------------------------------------------
# Le document est compilé dans un répertoire temporaire situé dans le dépôt (et
# non dans /tmp, qui peut être monté avec des options restrictives), puis le PDF
# est copié à l'emplacement demandé. Les fichiers auxiliaires de LaTeX ne
# polluent pas le dépôt.
latex_produire() { # $1 fichier .tex source, $2 fichier .pdf destination
    local src=$1 dst=$2 dir
    if ! command -v pdflatex >/dev/null 2>&1; then
        err "pdflatex est introuvable : installez texlive-latex-base pour générer les PDF."
        return 1
    fi
    dir=$(mktemp -d "$PDFDIR/.tex.XXXXXX" 2>/dev/null) || {
        err "impossible de créer un répertoire de compilation."
        return 1
    }
    cp "$src" "$dir/document.tex" || { rm -rf "$dir"; return 1; }

    if ! ( cd "$dir" && pdflatex -interaction=nonstopmode -halt-on-error document.tex >sortie.log 2>&1 ); then
        err "la compilation LaTeX a échoué."
        grep -E '^! |^l\.[0-9]+' "$dir/sortie.log" 2>/dev/null | head -n 8 >&2
        rm -rf "$dir"
        return 1
    fi

    mkdir -p "$(dirname "$dst")" || { rm -rf "$dir"; return 1; }
    cp "$dir/document.pdf" "$dst" || { rm -rf "$dir"; return 1; }
    rm -rf "$dir"
    return 0
}

# En-tête commun des documents produits.
latex_debut() { # $1 titre, $2 sous-titre
    cat <<'LATEX'
\documentclass[11pt,a4paper]{article}
\usepackage[T1]{fontenc}
\usepackage[utf8]{inputenc}
\usepackage{lmodern}
\usepackage{geometry}
\geometry{margin=2.1cm}
\usepackage{booktabs}
\usepackage{xcolor}
\usepackage{longtable}
\setlength{\LTleft}{0pt}
\setlength{\LTright}{0pt}
\usepackage{fancyhdr}
\definecolor{vbleu}{HTML}{1F4E79}
\definecolor{vgris}{HTML}{EEF2F6}
\pagestyle{fancy}
\fancyhf{}
\fancyhead[L]{\textcolor{vbleu}{\small Système de vote à distance}}
\fancyhead[R]{\small\thepage}
\renewcommand{\headrulewidth}{0.4pt}
\begin{document}
\thispagestyle{plain}
\begin{center}
LATEX
    printf '{\\LARGE\\bfseries\\color{vbleu} %s}\\\\[3pt]\n' "$1"
    printf '{\\large %s}\\\\[4pt]\n' "$2"
    printf '{\\small\\itshape généré le %s}\\par\n' "$(date '+%d/%m/%Y à %H:%M')"
    printf '\\end{center}\n\\vspace{6pt}\n'
}

latex_fin() { printf '\\end{document}\n'; }
