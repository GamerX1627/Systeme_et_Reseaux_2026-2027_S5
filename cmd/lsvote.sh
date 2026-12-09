#!/bin/bash
# =============================================================================
#  lsvote - liste des votes
#    lsvote <utilisateur>   votes créés par cet utilisateur
#    lsvote <motif>         votes dont le nom ou la question contient le motif
#
#  Règle de désambiguïsation (cf. pré-rapport §3) : si l'argument correspond à
#  l'auteur d'au moins un vote, on liste les votes de cet auteur ; sinon on
#  l'interprète comme un motif de recherche.
#  Lecture seule : verrou partagé.
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : lsvote <utilisateur | motif>

Liste les votes créés par un utilisateur, ou ceux dont le nom ou la question
contient le motif donné (recherche insensible à la casse).
EOF
}

case ${1:-} in
    '' | -h | --help)
        usage
        [ -n "${1:-}" ] && exit 0
        exit 1
        ;;
esac

arg=$1

lock_sh

# --- les identifiants, dans l'ordre croissant ---------------------------------
ids=$(cut -d';' -f1 "$INDEX" 2>/dev/null | sort -n)

# --- mode auteur ? -----------------------------------------------------------
# L'argument est un auteur dès qu'il apparaît comme « auteur= » dans un meta.
mode=motif
for id in $ids; do
    if [ "$(meta_get "$VOTE_HOME/$id/meta" auteur)" = "$arg" ]; then
        mode=auteur
        break
    fi
done

# --- collecte -----------------------------------------------------------------
lignes=()
for id in $ids; do
    [ -f "$VOTE_HOME/$id/meta" ] || continue
    nom=$(vote_name "$id")
    auteur=$(meta_get "$VOTE_HOME/$id/meta" auteur)
    question=$(meta_get "$VOTE_HOME/$id/meta" question)
    fin=$(meta_get "$VOTE_HOME/$id/meta" fin)
    etat=$(vote_etat "$VOTE_HOME/$id")
    nb=$(nb_votants "$VOTE_HOME/$id")

    if [ "$mode" = auteur ]; then
        [ "$auteur" = "$arg" ] || continue
    else
        # recherche insensible à la casse dans le nom et dans la question
        motif_min=$(printf '%s' "$arg" | tr '[:upper:]' '[:lower:]')
        nom_min=$(printf '%s' "$nom" | tr '[:upper:]' '[:lower:]')
        q_min=$(printf '%s' "$question" | tr '[:upper:]' '[:lower:]')
        trouve=0
        case $nom_min in *"$motif_min"*) trouve=1 ;; esac
        case $q_min in *"$motif_min"*) trouve=1 ;; esac
        [ "$trouve" = 1 ] || continue
    fi

    lignes+=("$id|$nom|$auteur|$etat|$fin|$nb")
done

unlock

journal lsvote "-"

# --- affichage ---------------------------------------------------------------
msg ""
if [ "$mode" = auteur ]; then
    msg "${C_B}Votes de $arg${C_0}"
else
    msg "${C_B}Votes dont le nom ou la question contient « $arg »${C_0}"
fi
msg ""

if [ ${#lignes[@]} -eq 0 ]; then
    msg "${C_D}  aucun vote.${C_0}"
    msg ""
    exit 0
fi

printf '  %3s  %-22s  %-12s  %-9s  %-16s  %3s\n' \
    "#" "nom" "auteur" "état" "fin" "vot."
printf '  %s\n' "$(printf '%.0s─' {1..75})"

for l in "${lignes[@]}"; do
    IFS='|' read -r id nom auteur etat fin nb <<<"$l"

    # troncature du nom pour l'alignement
    [ "${#nom}" -gt 22 ] && nom="${nom:0:21}…"
    [ "${#auteur}" -gt 12 ] && auteur="${auteur:0:11}…"

    printf '  %3s  %-22s  %-12s  %-9s  %-16s  %3s\n' \
        "$id" "$nom" "$auteur" "$etat" "$(fmt_jour "$fin")" "$nb"
done

msg ""
msg "${C_D}  ${#lignes[@]} vote(s).${C_0}"
msg ""

exit 0
