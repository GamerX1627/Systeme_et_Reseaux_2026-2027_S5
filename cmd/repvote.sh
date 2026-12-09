#!/bin/bash
# =============================================================================
#  repvote - participation à un vote
#    repvote <idvote|nom> <choix> [<choix> ...]
#    repvote -m <idvote|nom> <choix> [...]      (modifie une réponse précédente)
#
#  Contrôles : le vote doit être ouvert, les choix doivent exister, un vote à
#  choix unique n'accepte qu'une proposition, et un utilisateur ne vote qu'une
#  fois (sauf -m).
#
#  Toute la séquence « vérifier puis écrire » est une section critique : sans
#  verrou, deux réponses simultanées pourraient se perdre, ou un même votant
#  pourrait voter deux fois en contournant le contrôle (cf. pré-rapport §4).
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : repvote [-m] <idvote | nom> <choix> [<choix> ...]

  <choix>          numéro(s) de proposition, séparés par des espaces
  -m               remplace la réponse précédente (tant que le vote est ouvert)

Exemples :
  repvote 3 2            voter pour la proposition 2 du vote n°3
  repvote 3 1 3          vote à choix multiple : propositions 1 et 3
  repvote -m Sondage 2   modifier sa réponse au vote nommé « Sondage »
EOF
}

modifie=0
if [ "${1:-}" = "-m" ]; then
    modifie=1
    shift
fi

if [ $# -lt 2 ]; then
    usage
    exit 1
fi

ref=$1
shift

resolve_vote "$ref"

nom=$(vote_name "$VOTE_ID")
type=$(meta_get "$VOTE_DIR/meta" type)
nprop=$(awk 'NF' "$VOTE_DIR/propositions" | wc -l | tr -d ' ')

# --- validation des choix ----------------------------------------------------
# On refuse d'emblée un choix hors bornes ou en double, avant de prendre le
# verrou : inutile de bloquer les autres votants pour une saisie invalide.
choix=()
for c in "$@"; do
    case $c in
        '' | *[!0-9]*)
            err "choix invalide : « $c » (numéro de proposition attendu)."
            exit 1
            ;;
    esac
    if [ "$c" -lt 1 ] || [ "$c" -gt "$nprop" ]; then
        err "choix hors bornes : $c (ce vote propose $nprop propositions)."
        exit 1
    fi
    # dédoublonnage
    deja=0
    for d in "${choix[@]+"${choix[@]}"}"; do
        [ "$d" = "$c" ] && deja=1
    done
    [ "$deja" = 1 ] || choix+=("$c")
done

if [ ${#choix[@]} -eq 0 ]; then
    err "aucun choix fourni."
    exit 1
fi

if [ "$type" = unique ] && [ ${#choix[@]} -gt 1 ]; then
    err "ce vote est à choix unique : une seule proposition est attendue."
    exit 1
fi

# tri numérique puis écriture au format « 1,3 » (cf. pré-rapport §2)
chaine=$(printf '%s\n' "${choix[@]}" | sort -n | paste -sd, -)

# --- section critique --------------------------------------------------------
lock_ex

# l'état est revérifié sous verrou : le vote a pu être clos entre-temps
etat=$(vote_etat "$VOTE_DIR")
if [ "$etat" != ouvert ]; then
    unlock
    case $etat in
        ferme) err "le vote « $nom » a été clos par son auteur : participation impossible." ;;
        *)     err "le vote « $nom » est terminé : participation impossible." ;;
    esac
    exit 1
fi

deja_repondu=0
if [ -s "$VOTE_DIR/reponses" ] &&
   awk -F';' -v u="$VOTER" '$1 == u { found = 1 } END { exit !found }' "$VOTE_DIR/reponses"; then
    deja_repondu=1
fi

if [ "$deja_repondu" = 1 ] && [ "$modifie" = 0 ]; then
    unlock
    err "vous avez déjà répondu à ce vote (utilisez « repvote -m $VOTE_ID ... » pour modifier)."
    exit 1
fi

if [ "$deja_repondu" = 0 ] && [ "$modifie" = 1 ]; then
    warn "aucune réponse précédente : celle-ci est enregistrée comme première réponse."
fi

if [ "$deja_repondu" = 1 ]; then
    # remplacement : on réécrit le fichier sans la ligne de l'utilisateur, puis
    # on ajoute la nouvelle. Le mv final rend le changement atomique pour les
    # lecteurs qui auraient déjà le verrou partagé.
    tmp=$(mktemp "$VOTE_DIR/reponses.XXXXXX") || { unlock; die "écriture impossible."; }
    awk -F';' -v u="$VOTER" '$1 != u' "$VOTE_DIR/reponses" >"$tmp"
    printf '%s;%s\n' "$VOTER" "$chaine" >>"$tmp"
    mv -f "$tmp" "$VOTE_DIR/reponses"
else
    printf '%s;%s\n' "$VOTER" "$chaine" >>"$VOTE_DIR/reponses"
fi

unlock

journal repvote "$VOTE_ID"

# --- confirmation ------------------------------------------------------------
msg ""
if [ "$modifie" = 1 ] && [ "$deja_repondu" = 1 ]; then
    ok "Réponse modifiée pour le vote n°$VOTE_ID « $nom »."
else
    ok "Réponse enregistrée pour le vote n°$VOTE_ID « $nom »."
fi
for c in "${choix[@]}"; do
    libelle=$(sed -n "${c}p" "$VOTE_DIR/propositions")
    printf '   %2d) %s\n' "$c" "$libelle"
done
msg ""

exit 0
