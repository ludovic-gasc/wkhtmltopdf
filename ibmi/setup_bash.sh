#!/bin/sh
rm -f ~/.bash_profile ~/.bashrc

echo 'export PATH=/QOpenSys/pkgs/bin:/QOpenSys/usr/bin:/usr/ccs/bin:/QOpenSys/usr/bin/X11:/usr/sbin:.:/usr/bin' >> ~/.bash_profile
echo 'export LIBPATH=/QOpenSys/pkgs/lib:/QOpenSys/usr/lib' >> ~/.bash_profile
echo 'if [ -f ~/.bashrc ]; then . ~/.bashrc; fi' >> ~/.bash_profile

echo 'export PATH=/QOpenSys/pkgs/bin:/QOpenSys/usr/bin:/usr/ccs/bin:/QOpenSys/usr/bin/X11:/usr/sbin:.:/usr/bin' >> ~/.bashrc
echo 'export LIBPATH=/QOpenSys/pkgs/lib:/QOpenSys/usr/lib' >> ~/.bashrc

echo "Done"
cat ~/.bash_profile
echo "---"
cat ~/.bashrc
