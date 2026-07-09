# **Spécifications Techniques : Portage wkhtmltopdf sur IBM i (PASE)**

## **1\. Prérequis et Dépendances Système**

L'environnement cible est IBM i PASE (compatibilité binaire AIX). Toute la chaîne de compilation repose sur les paquets Open Source fournis par IBM via yum1.

* **Toolchain :** Utiliser yum pour installer gcc, gcc-c++, make, cmake, git, autoconf, automake, libtool3. Un compilateur GCC 10 ou ultérieur est requis pour le code C++ moderne.  
* **Dépendances Graphiques (X11) :** Bien que l'outil fonctionne en mode "headless", le moteur WebKit nécessite les bibliothèques clientes X11 pour calculer les surfaces de rendu. Installer obligatoirement : libX11-devel, libXrender-devel, libXext-devel, libXi-devel, fontconfig-devel, freetype-devel, libpng, libjpeg, zlib via les dépôts open source de l'AIX Toolbox5.  
* **Polices :** Installer des polices compatibles (comme liberation-fonts ou dejavu-fonts) et exécuter la commande système fc-cache \-fv pour reconstruire l'index Fontconfig et éviter le rendu de textes invisibles9.

## **2\. Récupération des Sources (Fork Qt Requis)**

Il est strictement impossible d'utiliser la version système de Qt. Le projet dépend d'un fork contenant des patchs spécifiques pour l'impression hors-écran.

* Cloner le dépôt principal de manière récursive pour inclure le sous-module Qt : git clone \--recursive https://github.com/wkhtmltopdf/wkhtmltopdf.git11.  
* Dans le répertoire du sous-module qt, vérifier que le code pointe bien sur le tag de révision wk\_4.8.713.

## **3\. Patchs Architecturaux Obligatoires (AIX / PowerPC Big-Endian)**

L'agent IA doit appliquer ces trois correctifs structurels au code et aux configurations avant toute tentative de compilation.

* **TOC Overflow (Éditeur de liens) :** La table des matières (TOC) XCOFF sous AIX est limitée à 64 Ko, ce qui est insuffisant pour WebKit. Modifier le fichier de spécification matérielle mkspecs/aix-g++-64/qmake.conf. Il faut impérativement ajouter les arguments \-qpic \-mcmodel=large à QMAKE\_CFLAGS et QMAKE\_CXXFLAGS, ainsi que le drapeau \-Wl,-bbigtoc à QMAKE\_LFLAGS15.  
* **Thread-Local Storage (TLS) :** L'usage du modèle TLS par défaut (local-exec) provoque l'erreur de chargement 0509-187 sur PASE lors du chargement des bibliothèques partagées. Injecter les drapeaux \-fPIC \-DPIC \-pthread à chaque étape de la compilation pour forcer le modèle global dynamique18.  
* **Correction JavaScriptCore (NaN-boxing) :** L'architecture matérielle PowerPC est Big-Endian. L'évaluation erronée de l'architecture 64 bits fausse les décalages de pointeurs JavaScript. Éditer le fichier src/3rdparty/webkit/Source/JavaScriptCore/wtf/Platform.h du sous-module Qt. Ajouter une condition garantissant que la macro \#define WTF\_USE\_JSVALUE64 1 est imposée lorsque l'architecture \_\_powerpc\_\_ ou \_AIX 64 bits est détectée19.

## **4\. Séquence de Configuration et Compilation**

L'assemblage se déroule en deux étapes.

* **Étape 1 : Framework Qt** Se placer dans le sous-module qt. Le compilateur Just-In-Time (JIT) de WebKit étant incompatible avec le Big-Endian, il doit être explicitement désactivé. Lancer la configuration avec la commande : ./configure \-platform aix-g++-64 \-nomake tools,examples,demos,docs,translations \-opensource \-prefix "../wkqt" \-no-webkit-jit14. Exécuter make, puis make install pour compiler et installer localement ce sous-module.  
* **Étape 2 : wkhtmltopdf** Revenir à la racine du projet parent wkhtmltopdf. Invoquer l'outil de gestion généré à l'étape précédente pour préparer le Makefile principal : ../wkqt/bin/qmake24. Lancer make pour finaliser la compilation et lier l'application au moteur WebKit patché.

#### **Sources des citations**

1. Recent DNF and YUM issues with newer python3 and curl builds | Open Source Development \- IBM Community, [https://community.ibm.com/community/user/discussion/recent-dnf-and-yum-issues-with-newer-python3-and-curl-builds](https://community.ibm.com/community/user/discussion/recent-dnf-and-yum-issues-with-newer-python3-and-curl-builds)  
2. AIX RPM installation and YUM / DNF \- wiki, [http://emmanuel.iffly.free.fr/doku.php?id=aix:aix\_yum\_install](http://emmanuel.iffly.free.fr/doku.php?id=aix:aix_yum_install)  
3. AIX Toolbox for Open Source Software : Downloads alpha \- IBM, [https://www.ibm.com/support/pages/aix-toolbox-open-source-software-downloads-alpha](https://www.ibm.com/support/pages/aix-toolbox-open-source-software-downloads-alpha)  
4. IBM i Open Source Updates December 2021 \- Korinne's Ramblings, [https://kadler.io/blog/2022-01-31-dec-2021-oss-updates/](https://kadler.io/blog/2022-01-31-dec-2021-oss-updates/)  
5. OpenJDK PowerPC/AIX Port, [https://cr.openjdk.org/\~simonis/tmp/README-ppc.html](https://cr.openjdk.org/~simonis/tmp/README-ppc.html)  
6. wkhtmltopdf depends on other shared libraries on Linux · Issue \#1515 \- GitHub, [https://github.com/wkhtmltopdf/wkhtmltopdf/issues/1515](https://github.com/wkhtmltopdf/wkhtmltopdf/issues/1515)  
7. Install, Uninstall, Upgrade,Shut Down Hubble Accelerator, [https://hubbledocs.insightsoftware.com/hc/en-us/articles/34858828118797-Install-Uninstall-Upgrade-Shut-Down-Hubble-Accelerator](https://hubbledocs.insightsoftware.com/hc/en-us/articles/34858828118797-Install-Uninstall-Upgrade-Shut-Down-Hubble-Accelerator)  
8. no libX11? | Open Source Development \- IBM Community, [https://community.ibm.com/community/user/discussion/no-libx11](https://community.ibm.com/community/user/discussion/no-libx11)  
9. Fonts \- ArchWiki, [https://wiki.archlinux.org/title/Fonts](https://wiki.archlinux.org/title/Fonts)  
10. Font Configuration On Fedora: Using Open Source Fonts \- SysTutorials, [https://www.systutorials.com/improving-fedora-font-rendering-with-open-software-and-fonts-only/](https://www.systutorials.com/improving-fedora-font-rendering-with-open-software-and-fonts-only/)  
11. wkhtmltopdf/INSTALL.md at master \- GitHub, [https://github.com/aristsoft/wkhtmltopdf/blob/master/INSTALL.md](https://github.com/aristsoft/wkhtmltopdf/blob/master/INSTALL.md)  
12. qt submodule needs updating · Issue \#5277 \- GitHub, [https://github.com/wkhtmltopdf/wkhtmltopdf/issues/5277](https://github.com/wkhtmltopdf/wkhtmltopdf/issues/5277)  
13. forked Qt 4.8 with wkhtmltopdf-specific patches \- GitHub, [https://github.com/wkhtmltopdf/qt](https://github.com/wkhtmltopdf/qt)  
14. Error message on running unitests on "account\_financial\_report\_webkit\_xls" · Issue \#33 · OCA/account-financial-reporting \- GitHub, [https://github.com/OCA/account-financial-reporting/issues/33](https://github.com/OCA/account-financial-reporting/issues/33)  
15. qt/LICENSE.LGPLv3 at wk\_4.8.7 · wkhtmltopdf/qt \- GitHub, [https://github.com/wkhtmltopdf/qt/blob/wk\_4.8.7/LICENSE.LGPLv3](https://github.com/wkhtmltopdf/qt/blob/wk_4.8.7/LICENSE.LGPLv3)  
16. D58250 \[AIX\]\[CMake\] Changes for building on AIX with XL and GCC \- LLVM Phabricator archive, [https://reviews.llvm.org/D58250](https://reviews.llvm.org/D58250)  
17. Gotchas When Building Software in PASE — IBM i OSS Docs documentation, [https://ibmi-oss-docs.readthedocs.io/en/latest/porting/GOTCHAS.html](https://ibmi-oss-docs.readthedocs.io/en/latest/porting/GOTCHAS.html)  
18. AIX: C++ application with shared Qt5Core lib dependency has thread-local-storage runtime issue \- Stack Overflow, [https://stackoverflow.com/questions/78729531/aix-c-application-with-shared-qt5core-lib-dependency-has-thread-local-storage](https://stackoverflow.com/questions/78729531/aix-c-application-with-shared-qt5core-lib-dependency-has-thread-local-storage)  
19. Which is Better Gnome or KDE? \- Install/Boot/Login \- openSUSE Forums, [https://forums.opensuse.org/t/which-is-better-gnome-or-kde/119399](https://forums.opensuse.org/t/which-is-better-gnome-or-kde/119399)  
20. Qt/qt-5/qtscript/src/3rdparty/javascriptcore/JavaScriptCore/wtf/Platform.h at master \- GitHub, [https://github.com/GarageGames/Qt/blob/master/qt-5/qtscript/src/3rdparty/javascriptcore/JavaScriptCore/wtf/Platform.h](https://github.com/GarageGames/Qt/blob/master/qt-5/qtscript/src/3rdparty/javascriptcore/JavaScriptCore/wtf/Platform.h)  
21. Problems when compiling on armv8 platform. · Issue \#30 · wkhtmltopdf/packaging \- GitHub, [https://github.com/wkhtmltopdf/packaging/issues/30](https://github.com/wkhtmltopdf/packaging/issues/30)  
22. Aspell Gui, [https://keithdhedger.github.io/pages/aspellgui/aspelgui.html](https://keithdhedger.github.io/pages/aspellgui/aspelgui.html)  
23. Package: qtwebkit / 2.3.4.dfsg-10 \- Debian Sources, [https://sources.debian.org/patches/qtwebkit/2.3.4.dfsg-10/](https://sources.debian.org/patches/qtwebkit/2.3.4.dfsg-10/)  
24. wkhtmltopdf patched qt? \- ubuntu 12.04 \- Stack Overflow, [https://stackoverflow.com/questions/10981960/wkhtmltopdf-patched-qt](https://stackoverflow.com/questions/10981960/wkhtmltopdf-patched-qt)