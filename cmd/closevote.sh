#!/bin/bash
# =============================================================================
#  closevote - clôture anticipée d'un vote
#  Réservée à l'auteur. L'état passe à « ferme » dans le fichier meta : le vote
#  n'accepte plus de réponse, mais reste consultable et ses résultats restent
#  disponibles (contrairement à rmvote).
#  Vérification de l'auteur et écriture dans la même section critique, sinon une
#  réponse pourrait être acceptée entre le contrôle et la clôture.
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : closevote <idvote | nom>

Clôt un vote avant sa date de fin. Seul son auteur peut le faire.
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

lock_ex

if ! require_auteur "$VOTE_DIR"; then
    unlock
    journal closevote "$VOTE_ID"
    exit 1
fi

etat=$(vote_etat "$VOTE_DIR")
case $etat in
    ferme)
        unlock
        err "le vote « $nom » est déjà clos."
        exit 1
        ;;
    termine)
        unlock
        err "le vote « $nom » est déjà terminé (date de fin dépassée) : inutile de le clore."
        exit 1
        ;;
esac

fin=$(meta_get "$VOTE_DIR/meta" fin)
if ! meta_set "$VOTE_DIR/meta" etat ferme; then
    unlock
    die "impossible de mettre à jour l'état du vote."
fi

unlock

journal closevote "$VOTE_ID"

msg ""
ok "Vote n°$VOTE_ID « $nom » clos."
msg "${C_D}  il devait se terminer le $(fmt_date "$fin").${C_0}"
msg ""

exit 0
