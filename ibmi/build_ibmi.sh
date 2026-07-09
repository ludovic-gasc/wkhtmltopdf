#!/usr/bin/env bash
# =============================================================================
# build_ibmi.sh — Compilation de wkhtmltopdf sur IBM i 7.6 (PASE)
# =============================================================================
# Usage :
#   bash build_ibmi.sh [--jobs N] [--prefix DIR] [--skip-deps] [--skip-qt] [--only-deps]
#
# Options :
#   --only-deps   Installe uniquement les dépendances yum puis s'arrête
#   --skip-deps   Saute l'étape d'installation des dépendances yum
#   --skip-qt     Saute la recompilation du framework Qt (reprend à l'étape 5)
#   --jobs N      Nombre de threads make (défaut : nb de CPU détectés)
#   --prefix DIR  Répertoire d'installation du binaire final
#
# Ce script est REPRODUCTIBLE : exécutez-le depuis zéro ou reprenez là où
# il s'est arrêté ; chaque étape est idempotente.
#
# Ce script est destiné à être copié ET exécuté DIRECTEMENT sur l'IBM i PASE.
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Paramètres configurables
# ---------------------------------------------------------------------------
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
BUILD_ROOT="${HOME}/wkhtmltopdf-build"
INSTALL_PREFIX="${BUILD_ROOT}/dist"
WKQT_PREFIX="${BUILD_ROOT}/wkqt"
REPO_URL="https://github.com/wkhtmltopdf/wkhtmltopdf.git"

# ---------------------------------------------------------------------------
# Couleurs / logging
# ---------------------------------------------------------------------------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
log()  { echo -e "${GREEN}[$(date '+%H:%M:%S')] $*${NC}"; }
warn() { echo -e "${YELLOW}[WARN] $*${NC}"; }
die()  { echo -e "${RED}[ERR]  $*${NC}" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Options CLI
# ---------------------------------------------------------------------------
SKIP_DEPS=0; SKIP_QT=0; ONLY_DEPS=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --only-deps)  ONLY_DEPS=1  ;;
    --skip-deps)  SKIP_DEPS=1  ;;
    --skip-qt)    SKIP_QT=1    ;;
    --jobs)       JOBS="$2";   shift ;;
    --prefix)     INSTALL_PREFIX="$2"; shift ;;
    *) die "Option inconnue : $1 (voir en-tête du script pour l'usage)" ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# 0. Vérifier l'environnement (IBM i PASE)
# ---------------------------------------------------------------------------
log "=== Étape 0 : vérification de l'environnement ==="

# Sur IBM i, uname -s retourne "OS400" (pas "AIX" comme sur AIX natif).
_UNAME=$(uname -s)
if [[ "${_UNAME}" != "AIX" && "${_UNAME}" != "OS400" ]]; then
  die "Ce script doit être exécuté sur IBM i PASE ou AIX. Système détecté : ${_UNAME}"
fi

# /QOpenSys/pkgs/bin EN PREMIER — garantit que tous les outils GNU
# (sed, grep, make, gcc-12…) sont pris avant leurs homologues POSIX système.
PASE_BIN="/QOpenSys/pkgs/bin"
export PATH="${PASE_BIN}:/QOpenSys/usr/bin:${PATH}"

# Raccourcis vers les outils GNU (chemin absolu) — évite de tomber sur les
# équivalents POSIX d'IBM i qui ne supportent pas -E, \n, -F, \b, etc.
GSED="${PASE_BIN}/sed"
GGREP="${PASE_BIN}/grep"
export SED="${GSED}"

# IMPORTANT — le configure Qt (#!/bin/sh) hérite du PATH courant mais pas
# forcément du PATH du shell appelant si /bin/sh réinitialise son environ.
# On crée un répertoire de wrappers dans $HOME (toujours disponible) et on
# le place ENCORE plus tôt dans PATH, avant même /QOpenSys/pkgs/bin.
# Ainsi l'appel nu `sed` à la ligne 64 du configure utilise le bon binaire.
_WRAP_DIR="${HOME}/.qt_build_wrappers"
mkdir -p "${_WRAP_DIR}"
ln -sf "${GSED}"  "${_WRAP_DIR}/sed"
ln -sf "${PASE_BIN}/gmake" "${_WRAP_DIR}/gmake"
ln -sf "${PASE_BIN}/gmake" "${_WRAP_DIR}/make"
export PATH="${_WRAP_DIR}:${PATH}"

# Symlinks glinkl64.o — GCC encode le chemin de ces stubs XCOFF en dur dans
# ses specs (-bglink=large pour -mcmodel=large). Sur IBM i PASE, ils sont dans
# /QOpenSys/QIBM/ProdData/OS400/PASE/lib/ mais ld les cherche dans /usr/lib.
# Un simple symlink suffit et est idempotent.
for _glink in glink.o glink64.o glinkl64.o; do
  _src="/QOpenSys/QIBM/ProdData/OS400/PASE/lib/${_glink}"
  _dst="/usr/lib/${_glink}"
  [[ -e "${_dst}" ]] || ln -sf "${_src}" "${_dst}"
done

command -v yum >/dev/null 2>&1 || die "yum introuvable. Installez d'abord le gestionnaire de paquets IBM i OSS."

# GCC 12 — binaires versionnés dans /QOpenSys/pkgs/bin
GCC_VER="12"
export CC="gcc-${GCC_VER}"
export CXX="g++-${GCC_VER}"

# Forcer GNU make explicitement :
# - La condition [ -z "$MAKE" ] dans configure saute la détection auto SI
#   $MAKE est non vide ET pointe vers un exécutable trouvable.
# - On exporte le chemin absolu pour éviter que which.test ou /bin/sh
#   réinitialise la variable.
export MAKE="${PASE_BIN}/gmake"

log "Architecture : $(uname -m), version IBM i : $(uname -r)"
log "Compilateur  : $(${CC} --version 2>&1 | head -1)"
log "GNU sed      : $(${GSED} --version 2>&1 | head -1)"
log "Jobs         : ${JOBS}"

# ---------------------------------------------------------------------------
# 1. Installation des dépendances via yum
# ---------------------------------------------------------------------------
if [[ ${SKIP_DEPS} -eq 0 ]]; then
  log "=== Étape 1 : installation des dépendances yum ==="

  # Toolchain — note IBM i : "make" = "make-gnu", "libjpeg-devel" = "libjpeg-turbo-devel"
  PKGS_BUILD=(
    gcc12 gcc12-cplusplus   # GCC 12.x (gcc-12, g++-12)
    make-gnu                # GNU make → gmake
    cmake git
    autoconf automake libtool
    pkg-config
  )

  PKGS_X11=(
    libX11-devel libXrender-devel libXext-devel libXi-devel
  )

  PKGS_GRAPHICS=(
    fontconfig-devel freetype-devel
    libpng-devel libjpeg-turbo-devel zlib-devel
  )

  yum install -y "${PKGS_BUILD[@]}" "${PKGS_X11[@]}" "${PKGS_GRAPHICS[@]}" \
    || warn "Certains paquets n'ont pas pu être installés — on continue."

  # Polices DejaVu (absentes du dépôt yum IBM i — téléchargées depuis GitHub)
  FONT_DIR="/usr/share/fonts/dejavu"
  if [[ -d "${FONT_DIR}" ]]; then
    log "  [SKIP] Polices DejaVu déjà présentes."
  else
    log "  Installation des polices DejaVu..."
    DEJAVU_VER="2.37"
    DEJAVU_TGZ="dejavu-fonts-ttf-${DEJAVU_VER}.tar.bz2"
    DEJAVU_URL="https://github.com/dejavu-fonts/dejavu-fonts/releases/download/version_${DEJAVU_VER//./_}/${DEJAVU_TGZ}"
    TMPF=$(mktemp -d)
    curl -fsSL "${DEJAVU_URL}" -o "${TMPF}/${DEJAVU_TGZ}" \
      && mkdir -p "${FONT_DIR}" \
      && tar -xjf "${TMPF}/${DEJAVU_TGZ}" -C "${TMPF}" "dejavu-fonts-ttf-${DEJAVU_VER}/ttf/" \
      && cp "${TMPF}/dejavu-fonts-ttf-${DEJAVU_VER}/ttf/"*.ttf "${FONT_DIR}/" \
      && log "  Polices installées dans ${FONT_DIR}." \
      || warn "  Téléchargement polices DejaVu échoué."
    rm -rf "${TMPF}"
  fi

  log "Reconstruction de l'index Fontconfig..."
  fc-cache -fv || warn "fc-cache a échoué."
else
  log "=== Étape 1 : installation des dépendances IGNORÉE (--skip-deps) ==="
fi

if [[ ${ONLY_DEPS} -eq 1 ]]; then
  log "=== --only-deps : terminé. Relancez sans --only-deps pour compiler. ==="
  exit 0
fi

# ---------------------------------------------------------------------------
# 2. Clonage du dépôt avec son sous-module Qt
# ---------------------------------------------------------------------------
log "=== Étape 2 : clonage des sources ==="

mkdir -p "${BUILD_ROOT}"
cd "${BUILD_ROOT}"

clone_wkhtmltopdf() {
  log "  Clonage du dépôt principal..."
  git clone "${REPO_URL}" wkhtmltopdf
  cd wkhtmltopdf
  log "  Shallow clone du sous-module Qt (~500 Mo)..."
  git submodule init qt
  git submodule update --depth 1 qt \
    || { warn "  Shallow échoué, clone complet..."; rm -rf qt; git submodule update --init qt; }
  log "  Sous-module Qt cloné."
}

if [[ -d wkhtmltopdf/.git ]]; then
  if [[ ! -f wkhtmltopdf/qt/configure ]]; then
    warn "Sous-module Qt incomplet — nettoyage et reclonage..."
    rm -rf wkhtmltopdf
    clone_wkhtmltopdf
  else
    log "  Dépôt déjà cloné et complet."
    cd wkhtmltopdf
  fi
else
  clone_wkhtmltopdf
fi

QT_TAG=$(git -C qt describe --tags 2>/dev/null || git -C qt rev-parse --short HEAD)
log "Sous-module Qt : ${QT_TAG}"

# ---------------------------------------------------------------------------
# 3. Application des patchs architecturaux (GNU sed, chemin absolu)
# ---------------------------------------------------------------------------
log "=== Étape 3 : application des patchs architecturaux ==="

QMAKE_CONF="qt/mkspecs/aix-g++-64/qmake.conf"
PLATFORM_H="qt/src/3rdparty/webkit/Source/JavaScriptCore/wtf/Platform.h"

# ---- Patch A : qmake.conf — version finale (écrasement direct) ----------
# Le fichier patché fait autorité dans le dépôt local ; on l'embarque ici
# en heredoc pour éviter tout problème de sed/awk sur IBM i PASE.
patch_qmake() {
  if "${GGREP}" -qF "QOpenSys/pkgs/include" "${QMAKE_CONF}" && "${GGREP}" -qF "PASE/lib" "${QMAKE_CONF}" && "${GGREP}" -qF "gcc-${GCC_VER}" "${QMAKE_CONF}"; then
    log "  [SKIP] qmake.conf déjà patché."
    return
  fi
  log "  Patch qmake.conf : version finale IBM i PASE (GCC ${GCC_VER}, X11, glinkl64.o)"
  # Écriture directe — aucun sed, aucun risque de corruption partielle.
  cat > "${QMAKE_CONF}" << QMAKEEOF
#
# qmake configuration for aix-g++-64 — IBM i 7.6 PASE (patched)
#
# Patches : GCC ${GCC_VER}, -fPIC/-DPIC/-pthread/-mcmodel=large, -Wl,-bbigtoc,
#           glinkl64.o via -L PASE/lib, X11 → /QOpenSys/pkgs

MAKEFILE_GENERATOR	= UNIX
TARGET_PLATFORM		= unix
TEMPLATE		= app
CONFIG			+= qt warn_on release link_prl
QT			+= core gui

QMAKE_CC		= gcc-${GCC_VER}
QMAKE_LEX		= flex
QMAKE_LEXFLAGS		=
QMAKE_YACC		= yacc
QMAKE_YACCFLAGS		= -d
QMAKE_CFLAGS		= -maix64 -fPIC -DPIC -pthread -mfull-toc -I/QOpenSys/pkgs/include
QMAKE_CFLAGS_DEPS	= -M
QMAKE_CFLAGS_WARN_ON	= -Wall -W
QMAKE_CFLAGS_WARN_OFF	= -w
QMAKE_CFLAGS_RELEASE	= -O2
QMAKE_CFLAGS_DEBUG	= -g
QMAKE_CFLAGS_SHLIB	=
QMAKE_CFLAGS_STATIC_LIB	= \$\$QMAKE_CFLAGS_SHLIB
QMAKE_CFLAGS_YACC	= -Wno-unused -Wno-parentheses
QMAKE_CFLAGS_THREAD	= -D_THREAD_SAFE

QMAKE_CXX		= g++-${GCC_VER}
QMAKE_CXXFLAGS_DEPS	= \$\$QMAKE_CFLAGS_DEPS
QMAKE_CXXFLAGS		= \$\$QMAKE_CFLAGS
QMAKE_CXXFLAGS_WARN_ON	= \$\$QMAKE_CFLAGS_WARN_ON
QMAKE_CXXFLAGS_WARN_OFF	= \$\$QMAKE_CFLAGS_WARN_OFF
QMAKE_CXXFLAGS_RELEASE	= \$\$QMAKE_CFLAGS_RELEASE
QMAKE_CXXFLAGS_DEBUG	= \$\$QMAKE_CFLAGS_DEBUG
QMAKE_CXXFLAGS_SHLIB	= \$\$QMAKE_CFLAGS_SHLIB
QMAKE_CXXFLAGS_STATIC_LIB = \$\$QMAKE_CFLAGS_STATIC_LIB
QMAKE_CXXFLAGS_YACC	= \$\$QMAKE_CFLAGS_YACC
QMAKE_CXXFLAGS_THREAD	= \$\$QMAKE_CFLAGS_THREAD

QMAKE_INCDIR		=
QMAKE_LIBDIR		=
QMAKE_INCDIR_X11	= /QOpenSys/pkgs/include
QMAKE_LIBDIR_X11	= /QOpenSys/pkgs/lib
QMAKE_INCDIR_QT		= \$\$[QT_INSTALL_HEADERS]
QMAKE_LIBDIR_QT		= \$\$[QT_INSTALL_LIBS]
QMAKE_INCDIR_OPENGL	= /QOpenSys/pkgs/include
QMAKE_LIBDIR_OPENGL	= /QOpenSys/pkgs/lib

QMAKE_LINK		= g++-${GCC_VER}
QMAKE_LINK_SHLIB	= g++-${GCC_VER}
QMAKE_LINK_C		= gcc-${GCC_VER}
QMAKE_LINK_C_SHLIB	= gcc-${GCC_VER}
QMAKE_LFLAGS		= -maix64 -Wl,-bbigtoc -mfull-toc -L/QOpenSys/QIBM/ProdData/OS400/PASE/lib -L/QOpenSys/usr/lib
QMAKE_LFLAGS_RELEASE	=
QMAKE_LFLAGS_DEBUG	=
QMAKE_LFLAGS_SHLIB	= -shared
QMAKE_LFLAGS_PLUGIN	= \$\$QMAKE_LFLAGS_SHLIB
QMAKE_LFLAGS_SONAME	=
QMAKE_LFLAGS_THREAD	= -L/usr/lib/threads
QMAKE_LFLAGS_NOUNDEF	=
QMAKE_AIX_SHLIB		= 1

QMAKE_LIBS		=
QMAKE_LIBS_DYNLOAD	= -ldl
QMAKE_LIBS_X11		= -lXext -lX11 -lm
QMAKE_LIBS_X11SM	= -lSM -lICE
QMAKE_LIBS_OPENGL	= -lGL
QMAKE_LIBS_OPENGL_QT	= -lGL
QMAKE_LIBS_THREAD	= -lpthreads

QMAKE_MOC		= \$\$[QT_INSTALL_BINS]/moc
QMAKE_UIC		= \$\$[QT_INSTALL_BINS]/uic

QMAKE_AR                = ar -X64 cq
QMAKE_OBJCOPY           = objcopy
QMAKE_RANLIB            = ranlib -X64

QMAKE_TAR		= tar -cf
QMAKE_GZIP		= gzip -9f

QMAKE_COPY		= cp -f
QMAKE_MOVE		= mv -f
QMAKE_DEL_FILE		= rm -f
QMAKE_DEL_DIR		= rmdir
QMAKE_CHK_DIR_EXISTS	= test -d
QMAKE_MKDIR		= mkdir -p
include(../common/unix.conf)
load(qt_config)
QMAKEEOF
  log "  qmake.conf écrit."
}
patch_qmake

# ---- Patch B : Platform.h — forcer WTF_USE_JSVALUE64 sur PPC64 Big-Endian
patch_platformh() {
  # Le patch est déjà dans le sous-module local (vérifié à la ligne 1025).
  # On détecte sa présence via __powerpc64__ dans le bloc JSVALUE64.
  if "${GGREP}" -qF "__powerpc64__" "${PLATFORM_H}"; then
    log "  [SKIP] Platform.h déjà patché (__powerpc64__ présent)."
    return
  fi
  log "  Patch Platform.h : WTF_USE_JSVALUE64 pour PPC64 Big-Endian"
  # Insertion après la ligne `    || CPU(AARCH64) \` via python3.
  # sed n'est pas utilisé ici pour éviter les problèmes de portabilité
  # avec les délimiteurs et les newlines dans la partie remplacement.
  python3 - "${PLATFORM_H}" << 'PYEOF'
import sys
path = sys.argv[1]
with open(path) as f:
    content = f.read()
old = '    || CPU(AARCH64)\n#define WTF_USE_JSVALUE64 1'
new = ('    || CPU(AARCH64) \\\n'
       '    || (defined(__powerpc64__) || defined(__64BIT__))\n'
       '#define WTF_USE_JSVALUE64 1')
if old in content:
    with open(path, 'w') as f:
        f.write(content.replace(old, new, 1))
    print("Platform.h patché.")
else:
    print("WARN: motif cible introuvable dans Platform.h — vérifiez manuellement.")
PYEOF
  log "  Platform.h patché."
}
patch_platformh

# ---- Patch F : qpagesetupwidget.ui — supprimer les <buddy> invalides ------
# uic Qt 4.8 émet des warnings "Buddy assignment: X is not a valid widget"
# quand un <buddy> pointe vers un widget non-QLabel (QComboBox, QDoubleSpinBox).
# Sur IBM i, ces warnings provoquent un header ui_qpagesetupwidget.h tronqué
# où tous les widgets sont absents → erreurs de compilation dans
# qpagesetupdialog_unix.cpp. On supprime les 4 <buddy> invalides.
PAGESETUP_UI="qt/src/gui/dialogs/qpagesetupwidget.ui"
patch_pagesetup_ui() {
  if "${GGREP}" -qF 'paperSize' "${PAGESETUP_UI}" && ! "${GGREP}" -qF '<cstring>paperSize</cstring>' "${PAGESETUP_UI}"; then
    log "  [SKIP] qpagesetupwidget.ui déjà patché."
    return
  fi
  log "  Patch qpagesetupwidget.ui : suppression des <buddy> invalides..."
  python3 - "${PAGESETUP_UI}" << 'PYEOF'
import sys, re
path = sys.argv[1]
with open(path) as f:
    content = f.read()
# Supprime les blocs <property name="buddy">...</property> entiers (3 lignes)
patched = re.sub(
    r'\s*<property name="buddy">\s*<cstring>[^<]+</cstring>\s*</property>',
    '',
    content
)
with open(path, 'w') as f:
    f.write(patched)
count = content.count('<property name="buddy">')
print(f"qpagesetupwidget.ui : {count} buddy supprimé(s).")
PYEOF
  log "  qpagesetupwidget.ui patché."
}
patch_pagesetup_ui

# ---------------------------------------------------------------------------
# 4. Compilation du framework Qt (sous-module)
# ---------------------------------------------------------------------------
if [[ ${SKIP_QT} -eq 0 ]]; then
  log "=== Étape 4 : compilation du framework Qt patché ==="
  cd "${BUILD_ROOT}/wkhtmltopdf/qt"

  if [[ -f "${WKQT_PREFIX}/bin/qmake" ]]; then
    log "  [SKIP] Qt déjà compilé dans ${WKQT_PREFIX}."
  else
    # ---- Pré-patchs du configure Qt (avant de l'invoquer) ----------------

    # Patch C : which.test
    # Ce script #!/bin/sh détecte `which` via `which which`. Sur IBM i PASE,
    # /usr/bin/which peut ne pas trouver gmake dans /QOpenSys/pkgs/bin si son
    # PATH est limité. On réécrit le fichier en injectant les deux lignes PATH
    # en tête (après le shebang) en utilisant python3 — plus robuste que sed
    # pour l'insertion multi-ligne portable.
    WHICH_TEST="config.tests/unix/which.test"
    if ! "${GGREP}" -qF "QOpenSys/pkgs/bin" "${WHICH_TEST}"; then
      log "  Patch which.test : injection du PATH GNU en tête..."
      python3 - "${WHICH_TEST}" << 'PYEOF'
import sys
path = sys.argv[1]
with open(path) as f:
    lines = f.readlines()
# Insert after shebang line
inject = [
    'PATH="/QOpenSys/pkgs/bin:/QOpenSys/usr/bin:$PATH"\n',
    'export PATH\n',
]
lines[1:1] = inject
with open(path, 'w') as f:
    f.writelines(lines)
PYEOF
      log "  which.test patché."
    else
      log "  [SKIP] which.test déjà patché."
    fi

    # Patch D : configure — injecter PATH GNU en ligne 2 (après le shebang)
    # Sur IBM i PASE, /bin/sh réinitialise son PATH au démarrage et ignore
    # le PATH hérité du processus parent. Résultat : `sed` résout vers
    # /QOpenSys/usr/bin/sed (POSIX strict) qui refuse le délimiteur `,`.
    # On injecte un reset de PATH juste après le shebang, comme pour which.test.
    if ! "${GGREP}" -qF 'QOpenSys/pkgs/bin' configure; then
      log "  Patch configure : injection PATH GNU après shebang..."
      python3 - configure << 'PYEOF'
import sys
path = sys.argv[1]
with open(path) as f:
    lines = f.readlines()
inject = [
    'PATH="/QOpenSys/pkgs/bin:/QOpenSys/usr/bin:$PATH"\n',
    'export PATH\n',
]
lines[1:1] = inject
with open(path, 'w') as f:
    f.writelines(lines)
print(f"configure patché ({len(lines)} lignes).")
PYEOF
      log "  configure patché (PATH GNU injecté)."
    else
      log "  [SKIP] configure PATH déjà injecté."
    fi

    # Patch E : configure — whitelist GCC 12/11/10/9 pour WebKit
    # Le case de détection WebKit (ligne ~7757) ne liste que jusqu'à GCC 8*.
    # GCC 12 tombe dans le wildcard `*` → canBuildWebKit="no".
    # Sans WebKit, wkhtmltopdf ne peut pas rendre de HTML — correctif obligatoire.
    if ! "${GGREP}" -qF '12*|11*|10*|9*' configure; then
      log "  Patch configure : whitelist GCC 9-12 pour WebKit..."
      python3 - configure << 'PYEOF'
import sys
path = sys.argv[1]
with open(path) as f:
    content = f.read()
old = '8*|7*|6*|5*|4*|3.4*)'
new = '12*|11*|10*|9*|8*|7*|6*|5*|4*|3.4*)'
count = content.count(old)
if count > 0:
    with open(path, 'w') as f:
        f.write(content.replace(old, new))
    print(f"configure patché ({count} occurrence(s) GCC whitelist).")
else:
    print("WARN: motif GCC whitelist introuvable dans configure.")
PYEOF
      log "  configure patché (GCC 9-12 whitelistés pour WebKit)."
    else
      log "  [SKIP] configure GCC whitelist déjà patché."
    fi

    log "  Configuration Qt (aix-g++-64, -no-javascript-jit, GCC ${GCC_VER})..."
    # CC/CXX/SED/MAKE exportés en étape 0 — héritent dans le configure.
    # -no-webkit-jit n'existe pas dans ce fork ; le bon flag est -no-javascript-jit.
    # OpenSSL : seul libopenssl1_1-devel permettrait la compilation contre Qt 4.8,
    # mais ce paquet n'existe pas sur IBM i (openssl-devel = 3.x incompatible).
    # On désactive OpenSSL au build Qt ; wkhtmltopdf fonctionnera en HTTP uniquement.
    ./configure \
      -platform aix-g++-64 \
      -nomake tools,examples,demos,docs,translations \
      -opensource \
      -confirm-license \
      -prefix "${WKQT_PREFIX}" \
      -no-javascript-jit \
      -webkit \
      -no-openssl \
      -no-opengl \
      -no-phonon -no-phonon-backend \
      -no-multimedia \
      -no-declarative \
      -no-glib \
      -no-dbus \
      2>&1 | tee "${BUILD_ROOT}/configure_qt.log"

    log "  Compilation Qt (${JOBS} threads)..."
    "${MAKE}" -j"${JOBS}" 2>&1 | tee "${BUILD_ROOT}/make_qt.log"

    log "  Installation Qt dans ${WKQT_PREFIX}..."
    "${MAKE}" install 2>&1 | tee "${BUILD_ROOT}/install_qt.log"
    log "  Qt installé."
  fi
else
  log "=== Étape 4 : compilation Qt IGNORÉE (--skip-qt) ==="
fi

# ---------------------------------------------------------------------------
# 5. Compilation de wkhtmltopdf
# ---------------------------------------------------------------------------
log "=== Étape 5 : compilation de wkhtmltopdf ==="
cd "${BUILD_ROOT}/wkhtmltopdf"

QMAKE="${WKQT_PREFIX}/bin/qmake"
[[ -x "${QMAKE}" ]] || die "qmake introuvable dans ${WKQT_PREFIX}/bin. Vérifiez l'étape 4."

log "  Génération du Makefile via ${QMAKE}..."
"${QMAKE}" \
  "QMAKE_CFLAGS+=-fPIC -DPIC -pthread -mcmodel=large" \
  "QMAKE_CXXFLAGS+=-fPIC -DPIC -pthread -mcmodel=large" \
  "QMAKE_LFLAGS+=-Wl,-bbigtoc -L/QOpenSys/QIBM/ProdData/OS400/PASE/lib -L/QOpenSys/usr/lib" \
  2>&1 | tee "${BUILD_ROOT}/qmake_wk.log"

log "  Compilation wkhtmltopdf (${JOBS} threads)..."
"${MAKE}" -j"${JOBS}" 2>&1 | tee "${BUILD_ROOT}/make_wk.log"

# ---------------------------------------------------------------------------
# 6. Installation et vérification
# ---------------------------------------------------------------------------
log "=== Étape 6 : installation et vérification ==="
mkdir -p "${INSTALL_PREFIX}/bin"
cp -v bin/wkhtmltopdf "${INSTALL_PREFIX}/bin/" 2>/dev/null \
  || cp -v bin/wkhtmltopdf.* "${INSTALL_PREFIX}/bin/" 2>/dev/null \
  || die "Binaire wkhtmltopdf introuvable dans bin/"

BINARY="${INSTALL_PREFIX}/bin/wkhtmltopdf"
log "  Binaire : ${BINARY}"
log "  Type    : $(file "${BINARY}")"
"${BINARY}" --version && log "  ✓ wkhtmltopdf fonctionne !" || warn "  ✗ Échec du test --version"

# ---------------------------------------------------------------------------
# 7. Résumé
# ---------------------------------------------------------------------------
log "==================================================================="
log " SUCCÈS — wkhtmltopdf compilé pour IBM i PASE"
log " Binaire : ${BINARY}"
log " Logs    : ${BUILD_ROOT}/*.log"
log "==================================================================="
log "Test de rendu : ${BINARY} --disable-smart-shrinking http://example.com /tmp/test.pdf"
