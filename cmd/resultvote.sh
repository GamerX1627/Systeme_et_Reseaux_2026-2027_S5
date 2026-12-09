#!/bin/bash
# =============================================================================
#  resultvote - résultats courants d'un vote
#  Décompte les réponses et affiche, pour chaque proposition, le nombre de voix,
#  le pourcentage et un histogramme en mode texte (cf. sujet).
#  Lecture seule : verrou partagé.
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

LARGEUR_BARRE=28
LARGEUR_LIBELLE=38

usage() {
    cat >&2 <<'EOF'
usage : resultvote <idvote | nom>

Affiche les résultats courants du vote : nombre de voix, pourcentage des
votants et histogramme en mode texte.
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
type=$(meta_get "$VOTE_DIR/meta" type)
etat=$(vote_etat "$VOTE_DIR")
fin=$(meta_get "$VOTE_DIR/meta" fin)
nb=$(nb_votants "$VOTE_DIR")

if [ "$nb" -eq 0 ]; then
    unlock
    journal resultvote "$VOTE_ID"
    msg ""
    msg "${C_B}Vote n°$VOTE_ID — $nom${C_0}   ${C_D}($(etat_libelle "$etat"))${C_0}"
    msg ""
    warn "aucune réponse pour le moment."
    msg ""
    exit 0
fi

# Décompte en une passe awk :
#   - premier fichier (propositions) : mémorisation des libellés ;
#   - second fichier (reponses)      : « utilisateur;1,3 » -> une voix par choix.
# La longueur de la barre est calculée dans awk, après connaissance du maximum,
# pour que les barres restent proportionnelles les unes aux autres.
resultats=$(
    awk -F';' -v largeur="$LARGEUR_BARRE" '
        FNR == NR { n++; prop[n] = $0; next }
        {
            if ($1 == "") next
            votants[$1] = 1
            m = split($2, choix, ",")
            for (i = 1; i <= m; i++) {
                c = choix[i] + 0
                if (c >= 1 && c <= n) voix[c]++
            }
        }
        END {
            nv = 0
            for (u in votants) nv++
            for (i = 1; i <= n; i++) if (voix[i] + 0 > max) max = voix[i] + 0
            for (i = 1; i <= n; i++) {
                v = voix[i] + 0
                pct = (nv > 0) ? (100 * v / nv) : 0
                b = (max > 0) ? int(v * largeur / max + 0.5) : 0
                if (v > 0 && b == 0) b = 1
                printf "%d\t%d\t%.1f\t%d\t%s\n", i, v, pct, b, prop[i]
            }
            printf "@@TOTAL\t%d\n", nv
        }
    ' "$VOTE_DIR/propositions" "$VOTE_DIR/reponses"
)

unlock

journal resultvote "$VOTE_ID"

# --- affichage ---------------------------------------------------------------
msg ""
msg "${C_B}Vote n°$VOTE_ID — $nom${C_0}   ${C_D}($(etat_libelle "$etat"), fin $(fmt_date "$fin"))${C_0}"
msg ""
msg "${C_D}  $question${C_0}"
msg ""

total=0
while IFS=$'\t' read -r num voix pct longueur libelle; do
    case $num in
        '@@TOTAL')
            total=$voix
            continue
            ;;
    esac

    # troncature du libellé pour garder les colonnes alignées
    if [ "${#libelle}" -gt "$LARGEUR_LIBELLE" ]; then
        libelle="${libelle:0:$((LARGEUR_LIBELLE - 1))}…"
    fi

    barre=""
    j=0
    while [ "$j" -lt "$longueur" ]; do
        barre="$barre█"
        j=$((j + 1))
    done

    printf '  %2d  %-*s %4d  %5s%%  %s\n' \
        "$num" "$LARGEUR_LIBELLE" "$libelle" "$voix" "$pct" "$barre"
done <<<"$resultats"

msg ""
if [ "$type" = multiple ]; then
    msg "${C_D}  $total votant(s) — vote à choix multiple : le total des voix peut dépasser le nombre de votants.${C_0}"
else
    msg "${C_D}  $total votant(s).${C_0}"
fi
msg ""

exit 0
