#!/bin/bash
# =============================================================================
#  statvote - statistiques d'un vote ou d'un auteur, au format PDF
#    statvote <idvote>                    statistiques du vote
#    statvote <utilisateur> [période]     synthèse des votes de l'utilisateur
#    statvote <idvote|utilisateur> [JJ/MM/AAAA-JJ/MM/AAAA]
#
#  Un argument numérique désigne un vote, sinon un utilisateur (cf. pré-rapport
#  §3). Le document est produit en LaTeX puis compilé par pdflatex.
# =============================================================================

set -u
. "$(dirname "$0")/../lib.sh"
vote_init

usage() {
    cat >&2 <<'EOF'
usage : statvote <idvote | nom | utilisateur> [JJ/MM/AAAA-JJ/MM/AAAA]

  <idvote|nom>    statistiques détaillées du vote (question, propositions,
                  voix, pourcentages, histogramme)
  <utilisateur>   synthèse des votes créés par cet utilisateur

  <période>       restreint les votes à leur date de création et l'activité
                  du journal à l'intervalle indiqué (défaut : tout).

Le document PDF est écrit dans <dépôt>/rapports/.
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
periode=${2:-}

# --- période -----------------------------------------------------------------
d1=0
d2=9999999999
per_lib="depuis la création du système"
if [ -n "$periode" ]; then
    vals=$(parse_periode "$periode") || {
        die "période invalide : « $periode » (format attendu JJ/MM/AAAA-JJ/MM/AAAA)"
    }
    read -r d1 d2 <<<"$vals"
    per_lib="du $(fmt_jour "$d1") au $(fmt_jour "$d2")"
fi

lock_sh

# Un argument numérique désigne un vote ; on accepte aussi le nom d'un vote
# existant (le sujet impose <idvote|nom>). Sinon, c'est un utilisateur.
if [[ $arg =~ ^[0-9]+$ ]] || [ -n "$(vote_id_by_name "$arg")" ]; then
    resolve_vote "$arg"
    mode=vote
else
    mode=utilisateur
    trouve=0
    for id in $(cut -d';' -f1 "$INDEX" 2>/dev/null | sort -n); do
        if [ "$(meta_get "$VOTE_HOME/$id/meta" auteur)" = "$arg" ]; then
            trouve=1
            break
        fi
    done
    if [ "$trouve" = 0 ]; then
        unlock
        die "aucun vote n'a été créé par « $arg »."
    fi
fi

# --- préparation du document -------------------------------------------------
slug=$(printf '%s' "$arg" | tr -c 'A-Za-z0-9._-' '_')
base="$PDFDIR/statvote-$slug-$(date +%Y%m%d-%H%M%S)"
tex="$base.tex"
pdf="$base.pdf"

: >"$tex"
if [ "$mode" = vote ]; then
    latex_debut "Statistiques du vote n°$VOTE_ID" "$(latex_escape "$(vote_name "$VOTE_ID")")" >>"$tex"
else
    latex_debut "Statistiques de l'utilisateur" "$(latex_escape "$arg")" >>"$tex"
fi

# =============================================================================
#  Mode « vote »
# =============================================================================
if [ "$mode" = vote ]; then
    nom=$(vote_name "$VOTE_ID")
    question=$(meta_get "$VOTE_DIR/meta" question)
    auteur=$(meta_get "$VOTE_DIR/meta" auteur)
    type=$(meta_get "$VOTE_DIR/meta" type)
    fin=$(meta_get "$VOTE_DIR/meta" fin)
    creation=$(meta_get "$VOTE_DIR/meta" creation)
    etat=$(vote_etat "$VOTE_DIR")
    nb=$(nb_votants "$VOTE_DIR")

    # participation enregistrée dans la période, d'après le journal
    part_periode=$(awk -F';' -v id="$VOTE_ID" -v a="$d1" -v b="$d2" '
        $3 == "repvote" && $4 == id && $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { u[$2] = 1 }
        END { n = 0; for (k in u) n++; print n }
    ' "$LOGFILE")

    {
        printf '%s\n' '\section*{Fiche du vote}'
        printf '%s\n' '\begin{tabular}{@{}ll@{}}' '\toprule'
        printf 'Auteur & %s\\\\\n' "$(latex_escape "$auteur")"
        printf 'Créé le & %s\\\\\n' "$(fmt_date "$creation")"
        printf 'Fin prévue & %s\\\\\n' "$(fmt_date "$fin")"
        printf 'État & %s\\\\\n' "$(latex_escape "$(etat_libelle "$etat")")"
        printf 'Type & %s\\\\\n' "$( [ "$type" = unique ] && printf 'choix unique' || printf 'choix multiple' )"
        printf 'Votants & %s\\\\\n' "$nb"
        printf '%s\n' '\bottomrule' '\end{tabular}'
        printf '\n\\vspace{8pt}\n'
        printf '%s\n' '\noindent\textbf{Question.} \emph{'"$(latex_escape "$question")"'}\par'
        printf '\n\\vspace{10pt}\n'
    } >>"$tex"

    if [ "$nb" -eq 0 ]; then
        printf '%s\n' "\\noindent Aucune réponse n'a encore été enregistrée pour ce vote.\\par" >>"$tex"
    else
        # Décompte : une voix par proposition, pourcentage calculé sur le nombre
        # de votants (un votant à choix multiple peut cocher plusieurs cases).
        resultats=$(
            awk -F';' '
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
                        cm = (max > 0) ? (v * 6.0 / max) : 0
                        printf "%d\t%d\t%.1f\t%.2f\t%s\n", i, v, pct, cm, prop[i]
                    }
                }
            ' "$VOTE_DIR/propositions" "$VOTE_DIR/reponses"
        )

        {
            printf '%s\n' '\section*{Résultats}'
            printf '%s\n' '\begin{longtable}{@{}r l r r l@{}}'
            printf '%s\n' '\toprule'
            printf '%s\n' '\# & Proposition & Voix & \% & Répartition\\'
            printf '%s\n' '\midrule' '\endhead'
        } >>"$tex"

        while IFS=$'\t' read -r num voix pct cm libelle; do
            if [ "$voix" -gt 0 ]; then
                barre="\\textcolor{vbleu}{\\rule{${cm}cm}{7pt}}"
            else
                barre=""
            fi
            printf '%s & %s & %s & %s & %s\\\\\n' \
                "$num" "$(latex_escape "$libelle")" "$voix" "$pct" "$barre" >>"$tex"
        done <<<"$resultats"

        {
            printf '%s\n' '\bottomrule' '\end{longtable}'
            printf '\n\\vspace{6pt}\n'
            printf '\\noindent %s votant(s) au total' "$nb"
            [ "$type" = multiple ] && printf ' (vote à choix multiple : le total des voix peut dépasser le nombre de votants)'
            printf '.\\par\n'
            printf '\n\\vspace{6pt}\n'
            if [ -n "$periode" ]; then
                printf '\\noindent\\textbf{Participation dans la période} (%s) : %s votant(s).\\par\n' \
                    "$(latex_escape "$per_lib")" "$part_periode"
            fi
        } >>"$tex"
    fi
fi

# =============================================================================
#  Mode « utilisateur »
# =============================================================================
if [ "$mode" = utilisateur ]; then
    nbvotes=0
    nbvotants_total=0
    lignes=""

    for id in $(cut -d';' -f1 "$INDEX" 2>/dev/null | sort -n); do
        [ -f "$VOTE_HOME/$id/meta" ] || continue
        [ "$(meta_get "$VOTE_HOME/$id/meta" auteur)" = "$arg" ] || continue

        creation=$(meta_get "$VOTE_HOME/$id/meta" creation)
        [ "$creation" -ge "$d1" ] && [ "$creation" -le "$d2" ] || continue

        nomv=$(vote_name "$id")
        etatv=$(vote_etat "$VOTE_HOME/$id")
        nbv=$(nb_votants "$VOTE_HOME/$id")
        nbvotes=$((nbvotes + 1))
        nbvotants_total=$((nbvotants_total + nbv))
        lignes="$lignes$id"$'\t'"$nomv"$'\t'"$etatv"$'\t'"$nbv"$'\t'"$creation"$'\n'
    done

    {
        printf '%s\n' '\section*{Synthèse}'
        printf '%s\n' '\begin{tabular}{@{}ll@{}}' '\toprule'
        printf 'Votes créés & %s\\\\\n' "$nbvotes"
        printf 'Votants cumulés & %s\\\\\n' "$nbvotants_total"
        printf 'Période & %s\\\\\n' "$(latex_escape "$per_lib")"
        printf '%s\n' '\bottomrule' '\end{tabular}'
        printf '\n\\vspace{10pt}\n'
    } >>"$tex"

    if [ "$nbvotes" -gt 0 ]; then
        {
            printf '%s\n' '\section*{Votes créés}'
            printf '%s\n' '\begin{longtable}{@{}r l l r l@{}}'
            printf '%s\n' '\toprule'
            printf '%s\n' '\# & Nom & État & Votants & Créé le\\'
            printf '%s\n' '\midrule' '\endhead'
        } >>"$tex"

        while IFS=$'\t' read -r id nomv etatv nbv creation; do
            [ -n "${id:-}" ] || continue
            printf '%s & %s & %s & %s & %s\\\\\n' \
                "$id" "$(latex_escape "$nomv")" "$(latex_escape "$etatv")" "$nbv" \
                "$(fmt_jour "$creation")" >>"$tex"
        done <<<"$lignes"

        printf '%s\n' '\bottomrule' '\end{longtable}' >>"$tex"
    else
        printf '%s\n' '\noindent Aucun vote créé sur la période demandée.\par' >>"$tex"
    fi

    # --- activité de cet utilisateur, d'après le journal ---------------------
    activite=$(awk -F';' -v u="$arg" -v a="$d1" -v b="$d2" '
        $2 == u && $1 + 0 >= a + 0 && $1 + 0 <= b + 0 { c[$3]++ ; total++ }
        END { for (k in c) printf "%s\t%d\n", k, c[k]; printf "@@TOTAL\t%d\n", total + 0 }
    ' "$LOGFILE" | sort)

    {
        printf '\n\\vspace{10pt}\n'
        printf '%s\n' '\section*{Activité enregistrée}'
        printf '%s\n' '\begin{tabular}{@{}lr@{}}' '\toprule'
        printf '%s\n' 'Commande & Nombre\\' '\midrule'
    } >>"$tex"

    while IFS=$'\t' read -r k v; do
        case $k in
            '@@TOTAL') printf '%s\n' '\midrule' "Total & $v\\\\" >>"$tex" ;;
            '') : ;;
            *) printf '%s & %s\\\\\n' "$(latex_escape "$k")" "$v" >>"$tex" ;;
        esac
    done <<<"$activite"

    printf '%s\n' '\bottomrule' '\end{tabular}' >>"$tex"
fi

# --- clôture du document -----------------------------------------------------
{
    printf '\n\\vfill\n'
    printf '\\noindent{\\footnotesize Document produit par \\texttt{statvote} — %s.}\\par\n' \
        "$(latex_escape "$per_lib")"
    latex_fin
} >>"$tex"

unlock

journal statvote "$arg"

msg ""
info "Compilation du document…"
if ! latex_produire "$tex" "$pdf"; then
    err "le document LaTeX a été conservé : $tex"
    exit 1
fi

msg ""
ok "PDF généré : $pdf"
msg "${C_D}  source LaTeX : $tex${C_0}"
msg ""

exit 0
