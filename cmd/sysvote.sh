#!/bin/bash
# =============================================================================
#  sysvote - statistiques générales du système de vote, au format PDF
#    sysvote [JJ/MM/AAAA-JJ/MM/AAAA]
#
#  Synthèse de l'activité depuis le lancement du système : nombre de votes,
#  de votants, d'actions, répartition par commande, par utilisateur et par jour.
#  Les votes supprimés par rmvote sont comptés à partir du journal d'activité :
#  leurs fichiers n'existent plus, mais la trace de la suppression subsiste
#  (cf. pré-rapport §5).
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : sysvote [JJ/MM/AAAA-JJ/MM/AAAA]

Produit un document PDF de statistiques sur l'ensemble du système : nombre de
votes, de votants, d'actions enregistrées, répartition par commande, par
utilisateur et par jour. La période est facultative (défaut : depuis le
lancement).
EOF
}

case ${1:-} in
    -h | --help) usage; exit 0 ;;
esac

periode=${1:-}
d1=0
d2=9999999999
per_lib="depuis le lancement du système"
if [ -n "$periode" ]; then
    vals=$(parse_periode "$periode") || die "période invalide : « $periode » (format attendu JJ/MM/AAAA-JJ/MM/AAAA)"
    read -r d1 d2 <<<"$vals"
    per_lib="du $(fmt_jour "$d1") au $(fmt_jour "$d2")"
fi

lock_sh

# --- inventaire --------------------------------------------------------------
ids=$(cut -d';' -f1 "$INDEX" 2>/dev/null | sort -n)
nbvotes=0
nbvotants=0
nbvotes_periode=0

for id in $ids; do
    [ -f "$VOTE_HOME/$id/meta" ] || continue
    nbvotes=$((nbvotes + 1))
    creation=$(meta_get "$VOTE_HOME/$id/meta" creation)
    [ "$creation" -ge "$d1" ] && [ "$creation" -le "$d2" ] && nbvotes_periode=$((nbvotes_periode + 1))
    [ -s "$VOTE_HOME/$id/reponses" ] || continue
    nbvotants=$((nbvotants + $(awk 'NF' "$VOTE_HOME/$id/reponses" | wc -l)))
done

# votants distincts, tous votes confondus
if [ "$nbvotes" -gt 0 ]; then
    votants_uniques=$(
        for id in $ids; do
            [ -s "$VOTE_HOME/$id/reponses" ] && cut -d';' -f1 "$VOTE_HOME/$id/reponses"
        done | sort -u | wc -l | tr -d ' '
    )
else
    votants_uniques=0
fi

# votes supprimés : une action rmvote dont le vote n'existe plus
supprimes=$(awk -F';' -v a="$d1" -v b="$d2" '
    $3 == "rmvote" && $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { v[$4] = 1 }
    END { for (k in v) n++; print n + 0 }
' "$LOGFILE")

# actions du journal dans la période
actions_total=$(awk -F';' -v a="$d1" -v b="$d2" '
    $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { n++ } END { print n + 0 }
' "$LOGFILE")

# --- agrégations -------------------------------------------------------------
par_cmd=$(awk -F';' -v a="$d1" -v b="$d2" '
    $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { c[$3]++ }
    END { for (k in c) printf "%s\t%d\n", k, c[k] }
' "$LOGFILE" | sort -t$'\t' -k2,2nr)

par_user=$(awk -F';' -v a="$d1" -v b="$d2" '
    $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { c[$2]++ }
    END { for (k in c) printf "%s\t%d\n", k, c[k] }
' "$LOGFILE" | sort -t$'\t' -k2,2nr | head -15)

par_jour=$(awk -F';' -v a="$d1" -v b="$d2" '
    $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { j = strftime("%d/%m/%Y", $1 + 0); c[j]++ }
    END { for (k in c) printf "%s\t%d\n", k, c[k] }
' "$LOGFILE" | sort -t/ -k3,3n -k2,2n -k1,1n)

# --- document ----------------------------------------------------------------
base="$PDFDIR/sysvote-$(date +%Y%m%d-%H%M%S)"
tex="$base.tex"
pdf="$base.pdf"

: >"$tex"
latex_debut "Statistiques du système de vote" "$per_lib" >>"$tex"

{
    printf '%s\n' '\section*{Synthèse}'
    printf '%s\n' '\begin{tabular}{@{}ll@{}}' '\toprule'
    printf 'Votes existants & %s\\\\\n' "$nbvotes"
    printf 'dont créés sur la période & %s\\\\\n' "$nbvotes_periode"
    printf 'Votes supprimés & %s\\\\\n' "$supprimes"
    printf 'Réponses enregistrées & %s\\\\\n' "$nbvotants"
    printf 'Votants distincts & %s\\\\\n' "$votants_uniques"
    printf 'Actions dans le journal & %s\\\\\n' "$actions_total"
    printf 'Période & %s\\\\\n' "$(latex_escape "$per_lib")"
    printf '%s\n' '\bottomrule' '\end{tabular}'
    printf '\n\\vspace{10pt}\n'
    printf '%s\n' "\noindent{\footnotesize Les votes supprimés sont dénombrés à partir du journal d'activité : leurs fichiers n'existent plus, mais la trace de la suppression subsiste.}\par"
    printf '\n\\vspace{10pt}\n'
} >>"$tex"

# --- activité par commande ---------------------------------------------------
if [ -n "$par_cmd" ]; then
    {
        printf '%s\n' '\section*{Activité par commande}'
        printf '%s\n' '\begin{longtable}{@{}l r@{}}'
        printf '%s\n' '\toprule' 'Commande & Nombre\\' '\midrule' '\endhead'
    } >>"$tex"
    while IFS=$'\t' read -r k v; do
        [ -n "${k:-}" ] || continue
        printf '%s & %s\\\\\n' "$(latex_escape "$k")" "$v" >>"$tex"
    done <<<"$par_cmd"
    printf '%s\n' '\bottomrule' '\end{longtable}' >>"$tex"
    printf '\n\\vspace{10pt}\n' >>"$tex"
fi

# --- activité par utilisateur ------------------------------------------------
if [ -n "$par_user" ]; then
    {
        printf '%s\n' '\section*{Utilisateurs les plus actifs}'
        printf '%s\n' '\begin{longtable}{@{}l r@{}}'
        printf '%s\n' '\toprule' 'Utilisateur & Actions\\' '\midrule' '\endhead'
    } >>"$tex"
    while IFS=$'\t' read -r k v; do
        [ -n "${k:-}" ] || continue
        printf '%s & %s\\\\\n' "$(latex_escape "$k")" "$v" >>"$tex"
    done <<<"$par_user"
    printf '%s\n' '\bottomrule' '\end{longtable}' >>"$tex"
    printf '\n\\vspace{10pt}\n' >>"$tex"
fi

# --- activité par jour -------------------------------------------------------
if [ -n "$par_jour" ]; then
    {
        printf '%s\n' '\section*{Activité par jour}'
        printf '%s\n' '\begin{longtable}{@{}l r@{}}'
        printf '%s\n' '\toprule' 'Jour & Actions\\' '\midrule' '\endhead'
    } >>"$tex"
    while IFS=$'\t' read -r k v; do
        [ -n "${k:-}" ] || continue
        printf '%s & %s\\\\\n' "$k" "$v" >>"$tex"
    done <<<"$par_jour"
    printf '%s\n' '\bottomrule' '\end{longtable}' >>"$tex"
    printf '\n\\vspace{10pt}\n' >>"$tex"
fi

# --- détail des votes --------------------------------------------------------
if [ "$nbvotes" -gt 0 ]; then
    {
        printf '%s\n' '\section*{Votes}'
        printf '%s\n' '\begin{longtable}{@{}r l l l r@{}}'
        printf '%s\n' '\toprule' '\# & Nom & Auteur & État & Votants\\' '\midrule' '\endhead'
    } >>"$tex"
    for id in $ids; do
        [ -f "$VOTE_HOME/$id/meta" ] || continue
        nomv=$(vote_name "$id")
        auteur=$(meta_get "$VOTE_HOME/$id/meta" auteur)
        etat=$(vote_etat "$VOTE_HOME/$id")
        nbv=$(nb_votants "$VOTE_HOME/$id")
        printf '%s & %s & %s & %s & %s\\\\\n' \
            "$id" "$(latex_escape "$nomv")" "$(latex_escape "$auteur")" \
            "$(latex_escape "$etat")" "$nbv" >>"$tex"
    done
    printf '%s\n' '\bottomrule' '\end{longtable}' >>"$tex"
else
    printf '%s\n' '\noindent Aucun vote dans le système.\par' >>"$tex"
fi

{
    printf '\n\\vfill\n'
    printf '\\noindent{\\footnotesize Document produit par \\texttt{sysvote} — %s.}\\par\n' \
        "$(latex_escape "$per_lib")"
    latex_fin
} >>"$tex"

unlock

journal sysvote "-"

msg ""
info "Compilation du document…"
if ! latex_produire "$tex" "$pdf"; then
    err "le document LaTeX a été conservé : $tex"
    exit 1
fi

msg ""
ok "PDF généré : $pdf"
msg "${C_D}  $nbvotes vote(s), $nbvotants réponse(s), $actions_total action(s) dans le journal.${C_0}"
msg ""

exit 0
