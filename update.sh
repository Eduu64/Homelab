#!/bin/sh
set -eu
cd "$(dirname "$0")"
base=${PROJECTS_DIR:-$(cd .. && pwd)}
update() (
  cd "$base/$1"
  [ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "Cambios locales en $1; cancelado" >&2; exit 1; }
  git pull --ff-only
  docker compose config --quiet
  docker compose up -d --build
  docker compose ps
)
sh networks.sh
case "${1:-all}" in
 all) for p in QUIZES Drive-PDF Boletines Latex-Studio; do update "$p"; done; ./install.sh;;
 monitor|Monitor) ./install.sh;;
 quizes|QUIZES) update QUIZES;;
 drive|Drive-PDF) update Drive-PDF;;
 boletines|Boletines) update Boletines;;
 latex|Latex-Studio) update Latex-Studio;;
 *) echo 'Uso: update.sh [all|monitor|quizes|drive|boletines|latex]' >&2; exit 1;;
esac
