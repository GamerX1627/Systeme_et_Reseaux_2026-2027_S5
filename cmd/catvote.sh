#!/bin/bash
# =============================================================================
#  catvote - affichage du contenu d'un vote
#  Montre la question, les propositions numérotées et l'état du vote.
#  Lecture seule : verrou partagé (plusieurs catvote simultanés possibles).
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : catvote <idvote | nom>

Affiche la question, les propositions numérotées et l'état d'un vote.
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

lock_sh

nom=$(vote_name "$VOTE_ID")
question=$(meta_get "$VOTE_DIR/meta" question)
auteur=$(meta_get "$VOTE_DIR/meta" auteur)
type=$(meta_get "$VOTE_DIR/meta" type)
fin=$(meta_get "$VOTE_DIR/meta" fin)
creation=$(meta_get "$VOTE_DIR/meta" creation)
etat=$(vote_etat "$VOTE_DIR")
nvotants=$(nb_votants "$VOTE_DIR")
mapfile -t props <"$VOTE_DIR/propositions"

# réponse déjà enregistrée par cet utilisateur, s'il y en a une
ma_reponse=$(awk -F';' -v u="$VOTER" '$1 == u { print $2; exit }' "$VOTE_DIR/reponses" 2>/dev/null)

unlock

journal catvote "$VOTE_ID"

# --- affichage ---------------------------------------------------------------
msg ""
msg "${C_B}Vote n°$VOTE_ID — $nom${C_0}"
msg "${C_D}  auteur    :${C_0} $auteur"
msg "${C_D}  créé le   :${C_0} $(fmt_date "$creation")"
msg "${C_D}  fin       :${C_0} $(fmt_date "$fin")"
msg "${C_D}  état      :${C_0} $(etat_libelle "$etat")"
msg "${C_D}  type      :${C_0} $( [ "$type" = unique ] && printf 'choix unique' || printf 'choix multiple' )"
msg "${C_D}  votants   :${C_0} $nvotants"
msg ""
msg "${C_B}  $question${C_0}"
msg ""
i=1
for p in "${props[@]}"; do
    printf '   %2d) %s\n' "$i" "$p"
    i=$((i + 1))
done
msg ""

# Rappel de la réponse de l'utilisateur : indispensable avant « repvote -m »,
# et explicite lorsqu'il tente de revoter sans -m.
if [ -n "$ma_reponse" ]; then
    printf '   %svotre réponse :%s ' "$C_J" "$C_0"
    premier=1
    for c in ${ma_reponse//,/ }; do
        libelle=$(sed -n "${c}p" "$VOTE_DIR/propositions")
        if [ "$premier" = 1 ]; then
            printf '%d) %s' "$c" "$libelle"
            premier=0
        else
            printf ', %d) %s' "$c" "$libelle"
        fi
    done
    printf '\n'
    msg ""
fi

exit 0
