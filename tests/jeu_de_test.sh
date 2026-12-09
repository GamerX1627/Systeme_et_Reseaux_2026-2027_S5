#!/bin/bash
# =============================================================================
#  jeu_de_test.sh - tests automatiques du système de vote
#
#  Chaque test vérifie un comportement attendu (succès ou refus). Le script
#  travaille dans un dépôt jetable (.test/jeu) et ne touche pas aux données
#  réelles. Il se termine par un bilan et un code de retour non nul si un test
#  échoue, ce qui permet de l'utiliser dans une chaîne d'intégration.
#
#  usage : tests/jeu_de_test.sh [-v]      (-v : affiche les sorties des commandes)
# =============================================================================

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
export VOTE_HOME="$ROOT/.test/jeu"
VERBEUX=0
[ "${1:-}" = "-v" ] && VERBEUX=1

if [ -t 1 ]; then
    V=$'\033[32m' R=$'\033[31m' B=$'\033[1m' D=$'\033[2m' N=$'\033[0m'
else
    V= R= B= D= N=
fi

OK=0
KO=0
ECHECS=()

reussi() {
    OK=$((OK + 1))
    printf '  %s✓%s %s\n' "$V" "$N" "$1"
}

echoue() {
    KO=$((KO + 1))
    ECHECS+=("$1")
    printf '  %s✗%s %s\n' "$R" "$N" "$1"
    [ -n "${2:-}" ] && printf '      %s%s%s\n' "$D" "$2" "$N"
}

titre() { printf '\n%s%s%s\n' "$B" "$1" "$N"; }

# -----------------------------------------------------------------------------
#  Outils
# -----------------------------------------------------------------------------
# Exécute une commande, mémorise sa sortie (stdout+stderr) dans SORTIE et son
# code dans CODE. Les variables d'environnement passées en préfixe (USER=...)
# sont respectées puisque l'on passe par env.
executer() {
    SORTIE=$("$@" 2>&1)
    CODE=$?
    [ "$VERBEUX" = 1 ] && printf '%s    $ %s -> %s%s\n' "$D" "$*" "$CODE" "$N"
    return 0
}

# Vérifie que la sortie contient un fragment.
contient() { # $1 description, $2 fragment attendu
    case $SORTIE in
        *"$2"*) reussi "$1" ;;
        *) echoue "$1" "attendu : « $2 » — obtenu : $(printf '%s' "$SORTIE" | head -c 200)" ;;
    esac
}

# Vérifie que la commande a réussi.
reussite() { # $1 description
    if [ "$CODE" -eq 0 ]; then reussi "$1"; else echoue "$1" "code $CODE — $SORTIE"; fi
}

# Vérifie que la commande a échoué.
echec() { # $1 description
    if [ "$CODE" -ne 0 ]; then reussi "$1"; else echoue "$1" "la commande aurait dû échouer"; fi
}

egal() { # $1 description, $2 attendu, $3 obtenu
    if [ "$2" = "$3" ]; then reussi "$1"; else echoue "$1" "attendu « $2 », obtenu « $3 »"; fi
}

# Crée un vote en alimentant l'entrée standard de newvote.
creer_vote() { # $1 nom, $2 question, $3 type, $4 date, $5 heure, $6... propositions
    local nom=$1 question=$2 type=$3 d=$4 h=$5
    shift 5
    {
        printf '%s\n' "$nom" "$question" "$#"
        printf '%s\n' "$@"
        printf '%s\n' "$type" "$d" "$h"
    } | "$ROOT/cmd/newvote.sh"
}

# Nombre de lignes d'un fichier, 0 si absent.
lignes() { [ -f "$1" ] && awk 'NF' "$1" | wc -l | tr -d ' ' || printf '0'; }

# -----------------------------------------------------------------------------
#  Remise à zéro
# -----------------------------------------------------------------------------
rm -rf "$VOTE_HOME"
mkdir -p "$VOTE_HOME"

printf '%s\n' "${B}Jeu de tests — système de vote${N}"
printf '%s\n' "${D}dépôt de test : $VOTE_HOME${N}"

# =============================================================================
titre "1. Création de votes"
# =============================================================================
SORTIE=$(creer_vote "Sondage" "Quel langage pour le projet ?" m 25/12/2026 18:00 Shell Awk Python 2>&1)
CODE=$?
reussite "newvote crée le premier vote"
contient "l'identifiant 1 est attribué" "Vote n°1"

SORTIE=$(creer_vote "Unique" "Un seul choix ?" u 26/12/2026 12:00 Oui Non 2>&1)
CODE=$?
reussite "newvote crée un vote à choix unique"

egal "l'index contient deux votes" "2" "$(lignes "$VOTE_HOME/index")"
egal "le prochain identifiant est 3" "3" "$(cat "$VOTE_HOME/next_id")"

# nom déjà pris
SORTIE=$(creer_vote "Sondage" "Autre question ?" u 27/12/2026 12:00 A B 2>&1)
CODE=$?
echec "un nom déjà utilisé est refusé"
contient "le refus explique le doublon" "existe déjà"

# nom numérique
SORTIE=$(creer_vote "42" "Question ?" u 27/12/2026 12:00 A B 2>&1)
CODE=$?
echec "un nom purement numérique est refusé"
contient "le refus explique la règle" "nom invalide"

# point-virgule
SORTIE=$(printf 'Virgule\nQuestion; avec point-virgule\n2\nA\nB\nu\n27/12/2026\n12:00\n' | "$ROOT/cmd/newvote.sh")
CODE=$?
echec "le séparateur « ; » est refusé dans la question"

# date passée
SORTIE=$(printf 'Passe\nQuestion ?\n2\nA\nB\nu\n01/01/2020\n12:00\n03/01/2020\n12:00\n' | "$ROOT/cmd/newvote.sh")
CODE=$?
echec "une date de fin passée est refusée"

# =============================================================================
titre "2. Consultation"
# =============================================================================
executer "$ROOT/cmd/catvote.sh" 1
reussite "catvote par identifiant"
contient "catvote affiche la question" "Quel langage pour le projet ?"
contient "catvote affiche les propositions" "2) Awk"

executer "$ROOT/cmd/catvote.sh" Sondage
reussite "catvote par nom"

executer "$ROOT/cmd/catvote.sh" inexistant
echec "catvote refuse un vote inconnu"
contient "le message distingue le vote inconnu" "aucun vote"

# =============================================================================
titre "3. Participation (repvote)"
# =============================================================================
executer "$ROOT/cmd/repvote.sh" 1 1
reussite "repvote enregistre une réponse"
egal "une réponse est enregistrée" "1" "$(lignes "$VOTE_HOME/1/reponses")"

executer "$ROOT/cmd/repvote.sh" 1 2
echec "un second vote du même utilisateur est refusé"
contient "le refus propose -m" "-m"

executer "$ROOT/cmd/repvote.sh" -m 1 2 3
reussite "repvote -m modifie la réponse"
egal "la réponse reste unique" "1" "$(lignes "$VOTE_HOME/1/reponses")"
egal "le nouveau choix est enregistré" "grey_duke;2,3" "$(cat "$VOTE_HOME/1/reponses")"

executer "$ROOT/cmd/repvote.sh" 2 1 2
echec "plusieurs choix refusés sur un vote à choix unique"

executer "$ROOT/cmd/repvote.sh" 2 99
echec "un choix hors bornes est refusé"
contient "le message précise les bornes" "hors bornes"

executer "$ROOT/cmd/repvote.sh" 2 1
reussite "repvote accepte un choix valide"

# =============================================================================
titre "4. Modification et clôture (editvote, closevote)"
# =============================================================================
SORTIE=$(creer_vote "Troisieme" "Question à modifier ?" u 28/12/2026 12:00 A B 2>&1)
CODE=$?
reussite "création d'un vote destiné à la modification"
id3=$(awk -F';' '$2=="Troisieme"{print $1}' "$VOTE_HOME/index")

executer "$ROOT/cmd/editvote.sh" 1
echec "editvote est refusé quand des réponses existent"

printf '\n\nn\nm\n\n' | "$ROOT/cmd/editvote.sh" "$id3" >/dev/null 2>&1
CODE=$?
egal "editvote modifie le type du vote" "multiple" "$(grep '^type=' "$VOTE_HOME/$id3/meta" | cut -d= -f2)"

env USER=autre "$ROOT/cmd/closevote.sh" "$id3" >/dev/null 2>&1
CODE=$?
echec "closevote est refusé à un non-auteur"

executer "$ROOT/cmd/closevote.sh" "$id3"
reussite "closevote fonctionne pour l'auteur"
egal "l'état du vote est « ferme »" "ferme" "$(grep '^etat=' "$VOTE_HOME/$id3/meta" | cut -d= -f2)"

executer "$ROOT/cmd/repvote.sh" "$id3" 1
echec "un vote clos n'accepte plus de réponse"
contient "le refus mentionne la clôture" "clos"

# vote dont la date de fin est dépassée (état forcé pour le test)
SORTIE=$(creer_vote "Perime" "Question périmée ?" u 31/12/2026 12:00 A B 2>&1)
id4=$(awk -F';' '$2=="Perime"{print $1}' "$VOTE_HOME/index")
sed -i 's/^fin=.*/fin=1000/' "$VOTE_HOME/$id4/meta"
executer "$ROOT/cmd/repvote.sh" "$id4" 1
echec "un vote dont la date est dépassée est refusé"
contient "le refus mentionne la fin" "terminé"

# =============================================================================
titre "5. Liste (lsvote)"
# =============================================================================
executer "$ROOT/cmd/lsvote.sh" grey_duke
reussite "lsvote par auteur"
contient "la liste contient Sondage" "Sondage"
contient "la liste contient Troisieme" "Troisieme"

executer "$ROOT/cmd/lsvote.sh" langage
reussite "lsvote par motif (question)"
contient "le motif trouve le vote" "Sondage"

executer "$ROOT/cmd/lsvote.sh" Troisieme
reussite "lsvote par motif (nom)"

executer "$ROOT/cmd/lsvote.sh" zzzz
reussite "lsvote sans résultat ne plante pas"
contient "le message indique l'absence de vote" "aucun vote"

# =============================================================================
titre "6. Résultats (resultvote)"
# =============================================================================
executer "$ROOT/cmd/resultvote.sh" 1
reussite "resultvote s'exécute"
contient "resultvote affiche les pourcentages" "%"
contient "resultvote affiche un histogramme" "█"
contient "resultvote indique le nombre de votants" "votant"

# pourcentage exact : un votant, deux choix sur trois propositions
SORTIE=$("$ROOT/cmd/resultvote.sh" 1 2>&1)
case $SORTIE in
    *"33.3%"* | *"100.0%"*) reussi "les pourcentages sont cohérents" ;;
    *) echoue "les pourcentages sont cohérents" "$SORTIE" ;;
esac

# =============================================================================
titre "7. Documents PDF (statvote, sysvote)"
# =============================================================================
avant=$(ls "$VOTE_HOME/rapports"/*.pdf 2>/dev/null | wc -l)
executer "$ROOT/cmd/statvote.sh" 1
reussite "statvote produit un document pour un vote"
contient "statvote annonce le PDF" "PDF généré"
contient "statvote écrit dans rapports/" "rapports/"

executer "$ROOT/cmd/statvote.sh" grey_duke
reussite "statvote produit un document pour un utilisateur"

executer "$ROOT/cmd/statvote.sh" 1 01/12/2026-31/12/2026
reussite "statvote accepte une période"

executer "$ROOT/cmd/statvote.sh" 1 32/12/2026-01/01/2027
echec "statvote refuse une période invalide"

executer "$ROOT/cmd/sysvote.sh"
reussite "sysvote produit un document"
contient "sysvote annonce le PDF" "PDF généré"

executer "$ROOT/cmd/sysvote.sh" 01/12/2026-31/12/2026
reussite "sysvote accepte une période"

apres=$(ls "$VOTE_HOME/rapports"/*.pdf 2>/dev/null | wc -l)
[ "$apres" -gt "$avant" ] && reussi "les PDF sont réellement créés" ||
    echoue "les PDF sont réellement créés" "$avant -> $apres"

# =============================================================================
titre "8. Suppression (rmvote)"
# =============================================================================
id=$(awk -F';' '$2=="Troisieme"{print $1}' "$VOTE_HOME/index")
env USER=autre "$ROOT/cmd/rmvote.sh" "$id" >/dev/null 2>&1
CODE=$?
echec "rmvote est refusé à un non-auteur"

printf 'n\n' | "$ROOT/cmd/rmvote.sh" "$id" >/dev/null 2>&1
CODE=$?
[ "$CODE" -eq 0 ] && reussi "rmvote annulé par confirmation négative" ||
    echoue "rmvote annulé par confirmation négative"
[ -d "$VOTE_HOME/$id" ] && reussi "le vote est conservé après annulation" ||
    echoue "le vote est conservé après annulation"

SORTIE=$(printf 'o\n' | "$ROOT/cmd/rmvote.sh" "$id" 2>&1)
CODE=$?
[ "$CODE" -eq 0 ] && reussi "rmvote confirmé supprime le vote" ||
    echoue "rmvote confirmé supprime le vote" "$SORTIE"
[ ! -d "$VOTE_HOME/$id" ] && reussi "le répertoire du vote a disparu" ||
    echoue "le répertoire du vote a disparu"
grep -q "^$id;" "$VOTE_HOME/index" && echoue "le vote est retiré de l'index" ||
    reussi "le vote est retiré de l'index"

executer "$ROOT/cmd/catvote.sh" "$id"
echec "le vote supprimé n'est plus consultable"

# =============================================================================
titre "9. Concurrence (verrous)"
# =============================================================================
SORTIE=$(creer_vote "Concurrent" "Vote concurrent ?" m 30/12/2026 18:00 A B C 2>&1)
idc=$(awk -F';' '$2=="Concurrent"{print $1}' "$VOTE_HOME/index")
reussi "création du vote de test de concurrence"

# huit utilisateurs répondent exactement en même temps
for u in u1 u2 u3 u4 u5 u6 u7 u8; do
    env USER="$u" "$ROOT/cmd/repvote.sh" "$idc" 1 >/dev/null 2>&1 &
done
wait
egal "aucune réponse n'est perdue en écriture concurrente" "8" "$(lignes "$VOTE_HOME/$idc/reponses")"

# cinq créations simultanées : identifiants tous distincts
for i in 1 2 3 4 5; do
    creer_vote "Parallele$i" "Question parallèle $i ?" u 30/12/2026 18:00 A B >/dev/null 2>&1 &
done
wait
nb=$(awk -F';' '$2 ~ /^Parallele/ {print $1}' "$VOTE_HOME/index" | sort -u | wc -l)
egal "cinq créations simultanées obtiennent cinq identifiants" "5" "$nb"
total=$(lignes "$VOTE_HOME/index")
uniques=$(cut -d';' -f1 "$VOTE_HOME/index" | sort -u | wc -l)
egal "l'index reste cohérent (pas de doublon d'identifiant)" "$total" "$uniques"

# =============================================================================
titre "10. Journal d'activité"
# =============================================================================
[ -s "$VOTE_HOME/log" ] && reussi "le journal est alimenté" || echoue "le journal est alimenté"
grep -q ";newvote;" "$VOTE_HOME/log" && reussi "le journal trace les créations" || echoue "le journal trace les créations"
grep -q ";repvote;" "$VOTE_HOME/log" && reussi "le journal trace les réponses" || echoue "le journal trace les réponses"
grep -q ";rmvote;" "$VOTE_HOME/log" && reussi "le journal conserve les suppressions" || echoue "le journal conserve les suppressions"

# le journal doit rester analysable : quatre champs par ligne
mauvaises=$(awk -F';' 'NF != 4' "$VOTE_HOME/log" | wc -l)
egal "chaque ligne du journal a quatre champs" "0" "$mauvaises"

# =============================================================================
titre "11. Interface (runvote : menu et ligne de commande)"
# =============================================================================
SORTIE=$(printf 'q\n' | "$ROOT/runvote" 2>&1)
CODE=$?
reussite "runvote démarre et se termine sur q"
contient "le menu est affiché" "Que voulez-vous faire"
contient "le menu propose de créer un vote" "Créer un vote"
contient "le menu propose les statistiques" "Statistiques"

SORTIE=$(printf '99\nq\n' | "$ROOT/runvote" 2>&1)
CODE=$?
contient "un choix hors menu est refusé" "choix invalide"

SORTIE=$(printf '6\nzzzz\nq\n' | "$ROOT/runvote" 2>&1)
CODE=$?
reussite "une action du menu s'exécute (lsvote)"
contient "l'action du menu produit sa sortie" "aucun vote"

# répondre depuis le menu : les propositions doivent être affichées avant la
# saisie des numéros (sinon on choisit à l'aveugle)
idp=$(awk -F';' '$2 == "Parallele2" { print $1 }' "$VOTE_HOME/index")
SORTIE=$(printf "3\n$idp\n1\nq\n" | "$ROOT/runvote" 2>&1)
CODE=$?
reussite "répondre à un vote depuis le menu"
contient "les propositions sont affichées avant la saisie" "1) A"
contient "la réponse est enregistrée" "Réponse enregistrée"

SORTIE=$(printf 'aide\nquit\n' | "$ROOT/runvote" -s 2>&1)
CODE=$?
reussite "runvote -s démarre en ligne de commande et se termine sur quit"
contient "l'invite vote> est affichée" "vote>"
contient "l'aide liste les commandes" "newvote"

SORTIE=$(printf 'commande_inconnue\nquit\n' | "$ROOT/runvote" -s 2>&1)
CODE=$?
contient "runvote signale une commande inconnue" "commande inconnue"

# =============================================================================
titre "12. Démonstration multi-votants"
# =============================================================================
SORTIE=$("$ROOT/tests/demo_multi.sh" -n 3 2>&1)
CODE=$?
reussite "le scénario de démo se déroule sans erreur"
contient "la démo crée son vote" "créé"
contient "la démo fait voter plusieurs personnes" "votant"
contient "la démo montre le refus du double vote" "déjà répondu"
contient "la démo produit un PDF" "PDF généré"
contient "la démo se termine" "Scénario terminé"

# =============================================================================
#  Bilan
# =============================================================================
printf '\n%s%s%s\n' "$B" "────────────────────────────────────────" "$N"
if [ "$KO" -eq 0 ]; then
    printf '  %s%d test(s) réussi(s)%s\n' "$B$V" "$OK" "$N"
else
    printf '  %s%d réussi(s)%s, %s%d échec(s)%s\n' "$V" "$OK" "$N" "$R" "$KO" "$N"
    for e in "${ECHECS[@]}"; do
        printf '    %s- %s%s\n' "$R" "$e" "$N"
    done
fi
printf '%s%s%s\n\n' "$B" "────────────────────────────────────────" "$N"

[ "$KO" -eq 0 ]
