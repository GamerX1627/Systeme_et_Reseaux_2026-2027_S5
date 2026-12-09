#!/bin/bash
# =============================================================================
#  editvote - modification d'un vote
#  Réservée à l'auteur, et autorisée seulement tant qu'aucune réponse n'a été
#  enregistrée (cf. sujet et pré-rapport §3).
#
#  Les nouvelles valeurs sont saisies AVANT de prendre le verrou, pour ne pas
#  bloquer les autres utilisateurs pendant la frappe. Le contrôle « aucune
#  réponse » est refait sous verrou : si quelqu'un a répondu entre-temps, la
#  modification est refusée plutôt que d'écraser un vote déjà utilisé.
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : editvote <idvote | nom>

Modifie la question, les propositions, le type ou la date de fin d'un vote.
Seul son auteur peut le faire, et uniquement si aucune réponse n'a encore été
enregistrée. Une saisie vide conserve la valeur actuelle.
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
type=$(meta_get "$VOTE_DIR/meta" type)
fin=$(meta_get "$VOTE_DIR/meta" fin)
etat=$(vote_etat "$VOTE_DIR")

if ! require_auteur "$VOTE_DIR"; then
    journal editvote "$VOTE_ID"
    exit 1
fi

if a_des_reponses "$VOTE_DIR"; then
    err "des réponses ont déjà été enregistrées : la modification n'est plus autorisée."
    journal editvote "$VOTE_ID"
    exit 1
fi

if [ "$etat" != ouvert ]; then
    err "ce vote n'est plus ouvert ($(etat_libelle "$etat")) : modification impossible."
    journal editvote "$VOTE_ID"
    exit 1
fi

mapfile -t anciennes <"$VOTE_DIR/propositions"

msg ""
msg "${C_B}Modification du vote n°$VOTE_ID « $nom »${C_0}"
msg "${C_D}  laissez vide pour conserver la valeur actuelle${C_0}"
msg ""

# --- question ----------------------------------------------------------------
ask "Question [$question] : " nq || exit 1
[ -n "$nq" ] || nq=$question
while ! sans_point_virgule "$nq"; do
    err "le caractère « ; » est réservé."
    ask "Question [$question] : " nq || exit 1
    [ -n "$nq" ] || nq=$question
done

# --- propositions ------------------------------------------------------------
nouvelles=("${anciennes[@]}")
if confirm "Modifier les propositions ?"; then
    while :; do
        ask "Nombre de propositions (2 à 10) [${#anciennes[@]}] : " n
        [ -n "$n" ] || n=${#anciennes[@]}
        case $n in *[!0-9]*) err "entrez un nombre entier."; continue ;; esac
        [ "$n" -ge 2 ] && [ "$n" -le 10 ] && break
        err "il faut entre 2 et 10 propositions."
    done
    nouvelles=()
    i=1
    while [ "$i" -le "$n" ]; do
        actuelle=${anciennes[$((i - 1))]:-}
        ask "  Proposition $i [$actuelle] : " p || exit 1
        [ -n "$p" ] || p=$actuelle
        while [ -z "$p" ] || ! sans_point_virgule "$p"; do
            err "proposition vide ou contenant « ; »."
            ask "  Proposition $i : " p || exit 1
        done
        nouvelles+=("$p")
        i=$((i + 1))
    done
fi

# --- type --------------------------------------------------------------------
courant_type=$( [ "$type" = unique ] && printf 'u' || printf 'm' )
while :; do
    ask "Type — u = choix unique, m = choix multiple [$courant_type] : " t
    [ -n "$t" ] || t=$courant_type
    case $t in
        u | U) type=unique;   break ;;
        m | M) type=multiple; break ;;
        *) err "répondez « u » ou « m »." ;;
    esac
done

# --- date de fin -------------------------------------------------------------
reponse=""
while [ -z "$reponse" ]; do
    ask "Nouvelle date de fin (JJ/MM/AAAA) [$(fmt_jour "$fin")] : " dj || exit 1
    if [ -z "$dj" ]; then
        fin2=$fin
        break
    fi
    ask "Heure (HH:MM) [$(date -d "@$fin" '+%H:%M')] : " dh || exit 1
    [ -n "$dh" ] || dh=$(date -d "@$fin" '+%H:%M')
    fin2=$(to_epoch "$dj" "$dh") || { err "date invalide : « $dj $dh »"; continue; }
    if [ "$fin2" -le "$(date +%s)" ]; then
        err "la date de fin doit être postérieure à maintenant."
        fin2=""
        continue
    fi
    reponse=1
done

# --- écriture sous verrou ----------------------------------------------------
lock_ex

if a_des_reponses "$VOTE_DIR"; then
    unlock
    err "une réponse a été enregistrée entre-temps : modification annulée."
    journal editvote "$VOTE_ID"
    exit 1
fi

printf '%s\n' "${nouvelles[@]}" >"$VOTE_DIR/propositions"
meta_set "$VOTE_DIR/meta" question "$nq"
meta_set "$VOTE_DIR/meta" type "$type"
meta_set "$VOTE_DIR/meta" fin "$fin2"

unlock

journal editvote "$VOTE_ID"

msg ""
ok "Vote n°$VOTE_ID « $nom » modifié."
msg ""

exit 0
