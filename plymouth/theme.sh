#!/bin/bash
# theme.sh DOSSIER : images de l'icône (point, 36 anneaux) pour un écran de 1080 px de haut
O=$1; I='#e0e2e8'; for i in $(seq 0 35); do r=$(awk "BEGIN{k=1080/1862;print (24+60*$i/36)*k}"); echo "-size 106x106 xc:none -fill none -stroke $I -strokewidth 2.32 -draw 'circle 52.5,52.5 52.5,$(awk "BEGIN{print 52.5+$r}")' $O/ring-$i.png"; done | xargs -P4 -L1 magick
magick -size 106x106 xc:none -fill "$I" -draw 'circle 52.5,52.5 52.5,61.78' $O/dot.png
