# Portage wkhtmltopdf sur IBM i 7.6 (PASE)

## Vue d'ensemble

Ce document retrace la démarche de compilation de wkhtmltopdf sur IBM i 7.6 en
environnement PASE (AIX-compatible, PowerPC 64-bit Big-Endian).  
Il recense tous les problèmes rencontrés, leur cause et leur solution, pour
qu'une nouvelle tentative puisse repartir des bonnes bases.

---

## 1. Architecture cible

| Propriété | Valeur |
|---|---|
| Système | IBM i 7.6 (OS/400) |
| Environnement | PASE (`uname -s` = `OS400`, pas `AIX`) |
| Architecture CPU | PowerPC 64-bit **Big-Endian** |
| Format binaire | XCOFF 64-bit |
| Gestionnaire de paquets | `yum` (dépôt `ibmi-base`) |
| Répertoire OSS | `/QOpenSys/pkgs/bin` |

---

## 2. Dépendances installées (via yum)

Tous les paquets suivants ont été installés avec succès. Les noms diffèrent des
distributions Linux classiques.

```bash
# Toolchain
yum install -y gcc12 gcc12-cplusplus make-gnu cmake git autoconf automake libtool pkg-config

# X11 (nécessaire même en mode headless pour WebKit)
yum install -y libX11-devel libXrender-devel libXext-devel libXi-devel

# Graphiques et compression
yum install -y fontconfig-devel freetype-devel libpng-devel libjpeg-turbo-devel zlib-devel
```

> **Paquets IBM i spécifiques :** `make` → `make-gnu`, `libjpeg-devel` → `libjpeg-turbo-devel`.  
> `dejavu-fonts` et `liberation-fonts` sont **absents** du dépôt ; les polices
> DejaVu ont été installées manuellement depuis GitHub releases dans `/usr/share/fonts/dejavu/`.

---

## 3. Patchs architecturaux appliqués

### 3a. `qt/mkspecs/aix-g++-64/qmake.conf`

Fichier **réécrit entièrement** (écrasement direct, pas de `sed`). Les modifications clés :

| Variable | Avant | Après | Raison |
|---|---|---|---|
| `QMAKE_CC` | `gcc` | `gcc-12` | GCC 12 requis (C++11) |
| `QMAKE_CXX` | `g++` | `g++-12` | idem |
| `QMAKE_LINK` | `g++` | `g++-12` | idem |
| `QMAKE_CFLAGS` | `-maix64` | + `-fPIC -DPIC -pthread -mcmodel=large` | TLS Global Dynamic (évite erreur `0509-187`) + TOC > 2 Go |
| `QMAKE_LFLAGS` | `-maix64` | + `-Wl,-bbigtoc -L/QOpenSys/QIBM/ProdData/OS400/PASE/lib -L/QOpenSys/usr/lib` | TOC XCOFF étendu + stubs XCOFF |
| `QMAKE_INCDIR_X11` | `/usr/X11R6/include` | `/QOpenSys/pkgs/include` | Emplacement réel IBM i OSS |
| `QMAKE_LIBDIR_X11` | `/usr/X11R6/lib` | `/QOpenSys/pkgs/lib` | idem |

### 3b. `qt/src/3rdparty/webkit/Source/JavaScriptCore/wtf/Platform.h`

Ajout d'une condition dans le bloc de sélection `WTF_USE_JSVALUE64` pour forcer
le bon mode NaN-boxing sur PPC64 Big-Endian :

```c
/* Avant */
#if (CPU(X86_64) && ...) || CPU(PPC64) || CPU(AARCH64)
#define WTF_USE_JSVALUE64 1

/* Après */
#if (CPU(X86_64) && ...) || CPU(PPC64) || CPU(AARCH64) \
    || (defined(__powerpc64__) || defined(__64BIT__))
#define WTF_USE_JSVALUE64 1
```

> **Raison :** GCC sur IBM i PASE peut ne pas définir `__ppc64__` mais définit
> `__powerpc64__` ou `__64BIT__`. Sans ce patch, JSValue utilise le mode
> JSVALUE32_64 incompatible avec les pointeurs 64-bit BE → crash garanti.

---

## 4. Problèmes rencontrés et solutions

### P1 — `uname -s` retourne `OS400` et non `AIX`

**Symptôme :** Le script détectait le système comme non supporté.  
**Solution :** Accepter `OS400` comme valeur valide dans le guard de détection.

### P2 — `glinkl64.o` introuvable (`ld: 0711-160`)

**Symptôme :**
```
ld: 0711-160 SEVERE ERROR: Cannot open file: /usr/lib/glinkl64.o
```
**Cause :** GCC encode le chemin des stubs XCOFF 64-bit en dur dans ses specs
(flag `-bglink=large` activé par `-mcmodel=large`). Sur IBM i PASE, ces stubs
sont dans `/QOpenSys/QIBM/ProdData/OS400/PASE/lib/` et non `/usr/lib`.  
**Solution :** Créer des symlinks idempotents :
```bash
for f in glink.o glink64.o glinkl64.o; do
  ln -sf /QOpenSys/QIBM/ProdData/OS400/PASE/lib/$f /usr/lib/$f
done
```

### P3 — `sed: unknown option to s` (délimiteur `|`)

**Symptôme :** Erreur non fatale au début du `./configure` Qt.  
**Cause :** Le `configure` Qt (shebang `#!/bin/sh`) appelle `sed` via `$SED`.
Si `$SED` n'est pas forcé, il peut tomber sur le `sed` POSIX d'IBM i
(`/QOpenSys/usr/bin/sed`) qui ne supporte pas `|` comme délimiteur.  
**Solution :** Exporter `SED=/QOpenSys/pkgs/bin/sed` avant d'appeler le configure.
Utiliser **le chemin absolu** du GNU sed dans tous les appels de patchs du script.

### P4 — `./configure[5097]: .../qt/qmake: not found` (`$MAKE` mal détecté)

**Symptôme :**
```
./configure[5097]: /home/ITZUSER/.../qt/qmake:  not found
gmake: *** No targets specified and no makefile found.
```
**Cause :** Le `which.test` interne du configure Qt utilise `/usr/bin/which`
(POSIX) qui ne cherche pas dans `/QOpenSys/pkgs/bin`. Il confond le répertoire
`qt/qmake/` avec la commande `make`, et `$MAKE` prend la valeur du chemin
du répertoire au lieu du binaire `gmake`.  
**Solution :** Exporter `MAKE=/QOpenSys/pkgs/bin/gmake` **avant** le configure,
ce qui court-circuite toute détection automatique.

### P5 — `sed` avec `|` dans les patchs du script

**Symptôme :** `sed -i 's|...|...|'` échouait silencieusement ou plantait.  
**Cause :** Selon le contexte d'appel, le `sed` POSIX IBM i était invoqué.  
**Solution :** Utiliser `${GSED}` (chemin absolu `/QOpenSys/pkgs/bin/sed`)
partout dans le script. Pour `patch_qmake`, réécriture complète du fichier via
heredoc `cat >` — aucun `sed`, aucun risque de corruption partielle.

### P6 — Clone Qt corrompu (`unable to write new index file`)

**Symptôme :**
```
fatal: unable to write new index file
fatal: Unable to checkout 'cb88757e...' in submodule path 'qt'
```
**Cause :** Interruption du clone Git en cours.  
**Solution :** Clone en deux temps — d'abord le dépôt principal, puis le
sous-module Qt avec `--depth 1` (shallow clone) pour limiter le volume et la
durée du transfert. Fallback vers un clone complet si le shallow échoue.

---

## 5. Variables d'environnement critiques à exporter

```bash
export PATH="/QOpenSys/pkgs/bin:/QOpenSys/usr/bin:${PATH}"
export CC="gcc-12"
export CXX="g++-12"
export SED="/QOpenSys/pkgs/bin/sed"
export MAKE="/QOpenSys/pkgs/bin/gmake"
```

---

## 6. Commande `./configure` Qt validée

```bash
./configure \
  -platform aix-g++-64 \
  -nomake tools,examples,demos,docs,translations \
  -opensource \
  -confirm-license \
  -prefix "${WKQT_PREFIX}" \
  -no-javascript-jit \
  -webkit \
  -no-opengl \
  -no-phonon -no-phonon-backend \
  -no-multimedia \
  -no-declarative \
  -no-glib \
  -no-dbus
```

> **Flags Qt invalides dans ce fork :** `-no-webkit-jit` n'existe pas.  
> Le bon flag pour désactiver le JIT de JavaScriptCore est `-no-javascript-jit`.  
> `-webkit` doit rester **activé** (c'est toute la raison d'être du fork).

---

## 7. État à la fin de cette session

| Étape | Statut |
|---|---|
| Dépendances yum | ✅ Installées (GCC 12.4, X11, fontconfig, polices DejaVu) |
| Symlinks `glinkl64.o` | ✅ Créés dans `/usr/lib/` |
| Clone wkhtmltopdf + Qt | ✅ Présents et nettoyés pour la prochaine session |
| Patch `qmake.conf` | ✅ Version finale dans le dépôt local |
| Patch `Platform.h` | ✅ Appliqué dans le dépôt local |
| `qmake` (link) | ✅ Se compile et se linke correctement |
| Configure Qt complet | ❌ Bloqué : `sed` POSIX + `$MAKE` mal détecté |
| Compilation Qt / wkhtmltopdf | ❌ Non atteint |

---

## 8. Fichiers modifiés dans le dépôt

- `qt/mkspecs/aix-g++-64/qmake.conf` — réécriture complète (patches IBM i)
- `qt/src/3rdparty/webkit/Source/JavaScriptCore/wtf/Platform.h` — patch JSValue64
- `build_ibmi.sh` — script de build reproductible
- `PORTING_IBMI.md` — ce document
