#!/usr/bin/env bash
# Combine a Panopto lecturer camera (UUID.DV.localview.mp4) with its
# corresponding screen recording (UUID.SCREEN.localview.mp4).  Panopto gives
# these two files different UUID prefixes, so matching is by their suffixes.
#
# Usage:
#   ./panopto-compose.sh [recording-directory] [output.mp4]
#
# With no arguments, process the current directory.  The automatic output name
# uses the SCREEN file's modification time, for example:
#   2026-12-04_09-30-00_lecture.mp4
#
# Licensed under GPL v 3.0. Script copyright (C) John Warburton 2026
set -euo pipefail

usage() {
    sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
}

if [[ ${1:-} == '-h' || ${1:-} == '--help' ]]; then
    usage
    exit 0
fi

command -v ffmpeg >/dev/null 2>&1 || {
    printf 'ffmpeg was not found in PATH.\n' >&2
    exit 127
}

recording_dir=${1:-.}
recording_dir=${recording_dir%/}
[[ -d "$recording_dir" ]] || {
    printf 'Not a directory: %s\n' "$recording_dir" >&2
    exit 2
}

shopt -s nullglob
lecturer_files=("$recording_dir"/*.DV.localview.mp4)
screen_files=("$recording_dir"/*.SCREEN.localview.mp4)

# Panopto assigns different UUID prefixes to its DV and SCREEN local recordings.
# One file of each suffix is the required input pair.
if ((${#lecturer_files[@]} != 1 || ${#screen_files[@]} != 1)); then
    printf 'Expected exactly one DV and one SCREEN local recording in %s\n' "$recording_dir" >&2
    printf 'DV files found: %d; SCREEN files found: %d\n' \
        "${#lecturer_files[@]}" "${#screen_files[@]}" >&2
    printf 'Use a directory containing one recording pair, or move unrelated local recordings elsewhere.\n' >&2
    exit 2
fi

lecturer=${lecturer_files[0]}
screen=${screen_files[0]}

# Use the screen recording's modification time for a readable local timestamp.
# BSD/macOS and GNU/Linux stat/date use different option spellings.
if [[ $(uname) == Darwin ]]; then
    epoch=$(stat -f %m "$screen")
    stamp=$(date -r "$epoch" '+%Y-%m-%d_%H-%M-%S')
else
    epoch=$(stat -c %Y "$screen")
    stamp=$(date -d "@$epoch" '+%Y-%m-%d_%H-%M-%S')
fi

output=${2:-"$recording_dir/${stamp}_lecture.mp4"}
[[ ! -e "$output" ]] || {
    printf 'Refusing to overwrite existing file: %s\n' "$output" >&2
    exit 1
}

# The variable names for these filters make clear which stages run once 
# before and after the repeated all-pass section.  
# They are joined with commas below, without spaces/newlines.
PRE_ALLPASS_STAGES=(
    'highpass=f=120:p=2'
    'highpass=f=120:p=2'
    'equalizer=f=3500:g=14'
)

# Deliberately 22 identical all-pass stages, after the single equalizer stage.
# Alter the number of stages to make the phase rotation more or less vicious.
ALLPASS_STAGES=()
for _ in {1..22}; do
    ALLPASS_STAGES+=('allpass=f=2000:t=k:w=15')
done

POST_ALLPASS_STAGES=(
    'dynaudnorm=g=5:m=50'
    'alimiter=limit=-10dB'
)

AUDIO_FILTER_STAGES=(
    "${PRE_ALLPASS_STAGES[@]}"
    "${ALLPASS_STAGES[@]}"
    "${POST_ALLPASS_STAGES[@]}"
)

# This creates our comma-separated FFmpeg audio filter.
AUDIO_FILTER=$(IFS=,; printf '%s' "${AUDIO_FILTER_STAGES[*]}")

# Video geometry and encoding settings go here.
FILTER_COMPLEX="[0:v]scale=240:-1[scaled];[1:0]scale=1280:720:lanczos[vidscaled];[vidscaled][scaled]overlay=x=1040:y=0[vout];[0:a]${AUDIO_FILTER}[aout]"

printf 'Lecturer: %s\nScreen:   %s\nOutput:   %s\n' "$lecturer" "$screen" "$output"

ffmpeg -i "$lecturer" -i "$screen" \
    -filter_complex "$FILTER_COMPLEX" \
    -map '[vout]' -map '[aout]' \
    -vcodec libx264 -preset slow -acodec libfdk_aac -crf 25 \
    -profile:a aac_he_v2 -vbr 3 \
    "$output"
