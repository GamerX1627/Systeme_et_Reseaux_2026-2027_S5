#!/bin/bash
# =============================================================================
#  demo_multi.sh - scénario de démonstration : plusieurs votants
#
#  Montre, sur une seule session, plusieurs personnes qui votent : l'identité
#  est portée par $USER, on la change donc le temps d'une commande
#  (USER=alice ./cmd/repvote.sh ...). C'est cette variable qui fonde le droit
#  de vote et l'unicité de la réponse ; ce n'est pas une authentification.
#
#  Le script travaille dans un dépôt jetable (.test/demo-multi) : il ne touche
#  ni à data/ ni à un VOTE_HOME existant.
#
#  usage : tests/demo_multi.sh [-n <nombre de votants>]
# =============================================================================

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
NB=5

while getopts "n:h" opt; do
    case $opt in
        n) NB=$OPTARG ;;
        h)
            sed -n '2,15p' "$0" | sed 's/^#  \{0,1\}//'
            exit 0
            ;;
        *) echo "usage : $0 [-n <nombre de votants>]" >&2; exit 1 ;;
    esac
done

case $NB in
    '' | *[!0-9]*) echo "nombre de votants invalide : $NB" >&2; exit 1 ;;
esac

if [ -t 1 ]; then
    B=$'\033[1m' D=$'\033[2m' V=$'\033[32m' J=$'\033[33m' N=$'\033[0m'
else
    B= D= V= J= N=
fi

# Dépôt jetable : jamais data/, pour ne pas mélanger avec de vraies données.
VOTE_HOME="$ROOT/.test/demo-multi"
export VOTE_HOME
rm -rf "$VOTE_HOME"

NOM_VOTE="Langages"
QUESTION="Quel langage utiliser pour le projet ?"
PROPOSITIONS=(Shell Awk Python C)

# Réponses préparées : un votant sur deux choisit plusieurs propositions.
REPONSES=("1 2" "3" "1" "2 3" "4" "1 3" "2" "1 4")
PRENOMS=(alice bob chloe dave emma farid gina hugo)

titre() { printf '\n%s%s%s\n' "$B" "$1" "$N"; }
etape() { printf '%s  → %s%s\n' "$J" "$1" "$N"; }

# -----------------------------------------------------------------------------
titre "1. Création du vote (par $USER)"
# -----------------------------------------------------------------------------
{
    printf '%s\n' "$NOM_VOTE" "$QUESTION" "${#PROPOSITIONS[@]}"
    printf '%s\n' "${PROPOSITIONS[@]}"
    printf 'm\n25/12/2026\n18:00\n'
} | "$ROOT/cmd/newvote.sh" >/dev/null 2>&1

idvote=$(awk -F';' -v n="$NOM_VOTE" '$2 == n { print $1 }' "$VOTE_HOME/index")
printf '  vote n°%s « %s » créé, %s propositions, choix multiple\n' \
    "$idvote" "$NOM_VOTE" "${#PROPOSITIONS[@]}"

# -----------------------------------------------------------------------------
titre "2. $NB personnes votent (une commande par personne)"
# -----------------------------------------------------------------------------
i=1
while [ "$i" -le "$NB" ]; do
    nom=${PRENOMS[$(((i - 1) % ${#PRENOMS[@]}))]}
    # si plus de votants que de prénoms, on suffixe pour rester unique
    [ "$i" -gt "${#PRENOMS[@]}" ] && nom="$nom$i"
    rep=${REPONSES[$(((i - 1) % ${#REPONSES[@]}))]}

    printf '  %s%-10s%s vote pour : %s\n' "$D" "$nom" "$N" "$rep"
    # shellcheck disable=SC2086
    USER="$nom" "$ROOT/cmd/repvote.sh" "$idvote" $rep >/dev/null 2>&1
    i=$((i + 1))
done

"$ROOT/cmd/resultvote.sh" "$idvote"

# -----------------------------------------------------------------------------
titre "3. Un même votant ne peut pas voter deux fois"
# -----------------------------------------------------------------------------
etape "alice retente un vote simple"
USER=alice "$ROOT/cmd/repvote.sh" "$idvote" 2 2>&1 | sed '/^$/d; s/^/     /'

# -----------------------------------------------------------------------------
titre "4. … mais il peut modifier sa réponse avec -m"
# -----------------------------------------------------------------------------
etape "alice remplace sa réponse par la proposition 4"
USER=alice "$ROOT/cmd/repvote.sh" -m "$idvote" 4 2>&1 | sed '/^$/d; s/^/     /'

"$ROOT/cmd/resultvote.sh" "$idvote"

# -----------------------------------------------------------------------------
titre "5. Document PDF de statistiques"
# -----------------------------------------------------------------------------
sortie=$("$ROOT/cmd/statvote.sh" "$idvote" 2>&1)
printf '%s\n' "$sortie" | grep -E "PDF généré" | sed 's/^/  /'
pdf=$(printf '%s\n' "$sortie" | sed -n 's/.*PDF généré : //p')

# -----------------------------------------------------------------------------
printf '\n%sScénario terminé.%s\n' "$B" "$N"
printf '  %s\n' "${D}Les données de cette démo sont dans :${N} $VOTE_HOME"
printf '  %s\n' "${D}Pour continuer à la main :${N} VOTE_HOME=$VOTE_HOME ./runvote"
[ -n "${pdf:-}" ] && printf '  %s\n' "${D}PDF :${N} $pdf"
printf '\n'

exit 0
