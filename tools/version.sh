#!/bin/sh
# Prints the build settings that tell one build from another. The release version is in project.yml.
# The build number is the commit's date and time in UTC. A commit count would repeat across
# branches, and a shallow clone or a ZIP does not know it.
cd "$(dirname "$0")/.." || exit 1
note=
# Only this folder's own .git counts. A ZIP may be unpacked inside some other repository.
if [ -e .git ] && made=$(git -c log.showSignature=false log -1 --abbrev=7 --format='%ct %h' 2>/dev/null); then
  changes=$(git status --porcelain --untracked-files=normal 2>/dev/null) && [ -z "$changes" ] || note=" + changes"
else
  # git fills this in when it makes a ZIP (see .gitattributes). Later edits cannot be seen there.
  made='$Format:%ct %h$'
  note=" from ZIP"
fi
case $made in
  [0-9]*) echo "CURRENT_PROJECT_VERSION=$(/bin/date -u -r "${made% *}" +%Y%m%d.%H%M%S) BUILD_COMMIT='${made#* }$note'" ;;
esac
