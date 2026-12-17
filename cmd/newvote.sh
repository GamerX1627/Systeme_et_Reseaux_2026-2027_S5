#!/bin/bash
# newvote - créer un vote

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

MAX_PROP=10

usage() { #Mode d'emploi de la commande new vote 
    cat >&2 <<'EOF'
usage : newvote

Création interactive d'un vote. Le nom sert à désigner le vote dans les autres
commandes ; il doit être unique, ne pas être un nombre, et ne contenir que des
lettres, chiffres, '.', '-' ou '_'.
EOF
}

# Ctrl-C : on supprime le vote en cours
CREATED=""
nettoyer() {
    unlock
    if [ -n "$CREATED" ] && [ -d "$CREATED" ]; then
        rm -rf "$CREATED"
    fi
    printf '\n' >&2
    warn "création annulée, rien n'a été enregistré."
    exit 130
}
trap nettoyer INT TERM
# fasi appel à ask dans lib.sh
demander() { # $1 invite, $2 variable : interrompt proprement sur fin d'entrée
    ask "$1" "$2" || { err "saisie interrompue."; exit 1; }
}

case ${1:-} in
    -h | --help) usage; exit 0 ;;
esac

msg ""
info "── Nouveau vote ──"
#boucle qui prends le nom du vote (s'assure de la validité des caractères et qu'il n'y a pas un vote avec le même nom déjà)
while :; do
    demander "Nom du vote (lettres, chiffres, . _ -) : " nom
    if ! valid_name "$nom"; then
        err "nom invalide : 1 à 40 caractères parmi A-Z a-z 0-9 . _ - (et pas uniquement des chiffres)."
        continue
    fi
    if [ -n "$(vote_id_by_name "$nom")" ]; then
        err "un vote nommé « $nom » existe déjà."
        continue
    fi
    break
done
# boucle qui prend la question du vote (pas de ; car c'est un séparateur de fichiers)
while :; do
    demander "Question : " question
    if [ -z "$question" ]; then
        err "la question ne peut pas être vide."
        continue
    fi
    if ! sans_point_virgule "$question"; then
        err "le caractère « ; » est réservé (séparateur des fichiers) et ne peut pas être utilisé."
        continue
    fi
    break
done
# nombre de choix pour le vote (entre 2 et $MAX_PROP)
while :; do
    demander "Nombre de propositions (2 à $MAX_PROP) : " nprop
    case $nprop in
        '' | *[!0-9]*) err "entrez un nombre entier."; continue ;;
    esac
    if [ "$nprop" -lt 2 ] || [ "$nprop" -gt "$MAX_PROP" ]; then
        err "il faut entre 2 et $MAX_PROP propositions."
        continue
    fi
    break
done

props=()
i=1
while [ "$i" -le "$nprop" ]; do
    while :; do
        demander "  Proposition $i : " p
        if [ -z "$p" ]; then
            err "proposition vide."
            continue
        fi
        if ! sans_point_virgule "$p"; then
            err "le caractère « ; » est réservé."
            continue
        fi
        break
    done
    props+=("$p")
    i=$((i + 1))
done

while :; do
    demander "Type de vote — u = choix unique, m = choix multiple [u] : " rep
    case ${rep:-u} in
        u | U | 1 | unique | simple)     type=unique;   break ;;
        m | M | 2 | multiple | multiples) type=multiple; break ;;
        *) err "répondez « u » ou « m »." ;;
    esac
done

fin=""
while :; do
    ask_fin fin
    rc=$?
    [ "$rc" -eq 0 ] && break
    [ "$rc" -eq 2 ] && { err "saisie interrompue."; exit 1; }
done
creation=$(date +%s)

lock_ex

# revérifier le nom sous verrou
if [ -n "$(vote_id_by_name "$nom")" ]; then
    unlock
    die "un vote nommé « $nom » a été créé entre-temps."
fi

id=$(alloc_vote_id)
dir=$(vote_dir "$id")
CREATED=$dir

if ! mkdir -p "$dir" 2>/dev/null; then
    unlock
    die "impossible de créer le répertoire du vote ($dir)"
fi

# même groupe que le dépôt (setgid)
chgrp --reference="$VOTE_HOME" "$dir" 2>/dev/null || true
chmod 2775 "$dir" 2>/dev/null || true

printf '%s\n' "${props[@]}" >"$dir/propositions"
: >"$dir/reponses"
meta_ecrire "$dir/meta" "$VOTER" "$question" "$creation" "$fin" "$type" "ouvert"

# index en dernier : pas de vote incomplet visible
printf '%s;%s\n' "$id" "$nom" >>"$INDEX"

CREATED=""
unlock

journal newvote "$id"

msg ""
ok "Vote n°$id « $nom » créé."
msg "${C_D}  question  :${C_0} $question"
msg "${C_D}  type      :${C_0} $( [ "$type" = unique ] && echo 'choix unique' || echo 'choix multiple' )"
msg "${C_D}  fin       :${C_0} $(fmt_date "$fin")"
msg "${C_D}  propositions :${C_0}"
i=1
for p in "${props[@]}"; do
    printf '    %2d) %s\n' "$i" "$p"
    i=$((i + 1))
done
msg ""
msg "${C_D}  les participants répondent avec : repvote $id 1 [2 ...]${C_0}"
msg ""

exit 0
