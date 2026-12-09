#!/bin/bash
# =============================================================================
#  rmvote - suppression d'un vote
#  Réservée à l'auteur, après confirmation explicite. Le répertoire et la ligne
#  d'index disparaissent ; le journal, lui, conserve la trace de la suppression
#  (c'est ce qui permet à sysvote de compter les votes supprimés).
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : rmvote <idvote | nom>

Supprime définitivement un vote et ses réponses, après confirmation.
Seul son auteur peut le faire.
EOF
}

case ${1:-} in
    '' | -h | --help)
        usage
        [ -n "${1:-}" ] && exit 0
        exit 1
        ;;
esac

resolve_vote "$1"

nom=$(vote_name "$VOTE_ID")
question=$(meta_get "$VOTE_DIR/meta" question)
nb=$(nb_votants "$VOTE_DIR")

if ! require_auteur "$VOTE_DIR"; then
    journal rmvote "$VOTE_ID"
    exit 1
fi

# Avertissement explicite : la suppression est définitive et emporte les
# réponses déjà enregistrées.
msg ""
msg "${C_B}Suppression du vote n°$VOTE_ID « $nom »${C_0}"
msg "${C_D}  question :${C_0} $question"
msg "${C_D}  réponses :${C_0} $nb"
warn "cette action est définitive : les réponses seront perdues."
if ! confirm "Confirmer la suppression ?"; then
    msg "${C_D}suppression annulée.${C_0}"
    journal rmvote "$VOTE_ID"
    exit 0
fi

lock_ex

# revérification sous verrou : le vote a pu être supprimé entre-temps
if ! vote_existe "$VOTE_ID"; then
    unlock
    die "ce vote n'existe plus."
fi

if ! rm -rf "$VOTE_DIR"; then
    unlock
    die "impossible de supprimer $VOTE_DIR"
fi
index_retirer "$VOTE_ID"

unlock

journal rmvote "$VOTE_ID"

msg ""
ok "Vote n°$VOTE_ID « $nom » supprimé."
msg ""

exit 0
