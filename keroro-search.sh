#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Based on magic-tape, written by Christos Angelopoulos in March 2023.
# https://gitlab.com/christosangel/magic-tape
# Adapted for keroro-search by ahloiscreamo on 2026-07-30.

# Needs bash v4.2+ for 'declare'
bash_version_min="4.2"
if [ -z "$BASH_VERSION" ] || [[ "${BASH_VERSION%%[^0-9.]*}" < "$bash_version_min" ]]; then
    echo "Error: This script requires Bash version $bash_version_min or higher."
    exit 1
fi

set -o pipefail
shopt -s nullglob

# Keep bash features in subshells like fzf
SHELL="$(command -v bash)"

# ueberzugpp is used for image previews
IMAGE_SUPPORT="ueberzugpp"

function print_menu_banner ()
{
 local line
 while IFS= read -r line; do
   printf '%b%s%b\n' "${Yellow}${bold}" "$line" "$normal"
 done <<'BANNER'
     __                                                              __
    / /_____  _________  _________        ________  ____ ___________/ /_
   / //_/ _ \/ ___/ __ \/ ___/ __ \______/ ___/ _ \/ __ `/ ___/ ___/ __ \
  / ,< /  __/ /  / /_/ / /  / /_/ /_____(__  )  __/ /_/ / /  / /__/ / / /
 /_/|_|\___/_/   \____/_/   \____/     /____/\___/\__,_/_/   \___/_/ /_/
BANNER
}

function load_colors(){
 if [[ $COLORED_MESSAGES == "yes" ]];
 then
  Yellow="\e[33m"
  Green="\e[32m"
  Red="\e[31m"
  Magenta="\e[35m"
  Cyan="\e[36m"
  Gray="\e[90m"
  Black="\e[30m" 
  bold="\x1b[1m"
  normal="\e[m"
 else
  Yellow="";
  Green="";
  Red="" ;
  Magenta="" ;
  Cyan="" ;
  Gray="" ;
  bold="" ;
  normal=""
 fi;
}
function notify() {
    [ "${NOTIFICATION_ENABLED:-yes}" == "no" ] && return 0;

    command -v notify-send >/dev/null && {
        notify-send -t "$1" -i "$2" "keroro-search" "$3"
        return 0
    }
    [ -n "$KITTY_PID" ] && [ $kitty_version -gt 35 ] && {
        case "$(uname -s)" in
            # FIXME: For some reason `-p` does not work on macOS
            Darwin) kitty @ kitten notify -s silent -e $(($1 / 1000))s "keroro-search" "$3" ;;
            *) kitty @ kitten notify -s silent -e $(($1 / 1000))s -p "$2" "keroro-search" "$3" ;;
        esac
        return 0
    }
    command -v osascript >/dev/null && {
        osascript -e "display notification \"$3\" with title \"keroro-search\""
        return 0
    }
    return 1
}

# Match the requested short side for landscape and portrait video.
# Prefer VP9, then AVC1, and keep all fallbacks within the limit.
function get_video_format ()
{
 local resolution="$1"
 local landscape='[aspect_ratio>=?1]' portrait='[aspect_ratio<1]'
 local exact_vp9="bv${landscape}[height=$resolution][vcodec^=vp9]+ba/bv${portrait}[width=$resolution][vcodec^=vp9]+ba"
 local exact_avc="bv${landscape}[height=$resolution][vcodec^=avc1]+ba/bv${portrait}[width=$resolution][vcodec^=avc1]+ba"
 local capped_vp9="bv${landscape}[height<=$resolution][vcodec^=vp9]+ba/bv${portrait}[width<=$resolution][vcodec^=vp9]+ba"
 local capped_avc="bv${landscape}[height<=$resolution][vcodec^=avc1]+ba/bv${portrait}[width<=$resolution][vcodec^=avc1]+ba"
 local capped_other="bv${landscape}[height<=$resolution][vcodec!=?av01]+ba/bv${portrait}[width<=$resolution][vcodec!=?av01]+ba"
 local capped_combined="b${landscape}[height<=$resolution][vcodec!=?av01]/b${portrait}[width<=$resolution][vcodec!=?av01]"
 printf '%s\n' "$exact_vp9/$exact_avc/$capped_vp9/$capped_avc/$capped_other/$capped_combined"
}

# Shared video/audio playback with visible errors on failure.
# Usage: play_media "<format_arg or empty for default>" "<url>" [extra mpv args...]
# Previously every call site silenced mpv (--msg-level=all=no, no stderr
# capture) so a failing yt-dlp/POT-token extraction never showed *why* it
# failed - it just said "Playback failed, retrying" with no evidence.
# This keeps the retry behavior but logs stderr and prints the last error
# if every attempt fails, so the real cause (cookie lock, POT token
# failure, network, etc.) is visible instead of hidden.
function play_media ()
{
 local format_arg="$1"; shift
 local target_url="$1"; shift
 local extra_args=("$@")

 # pass format and browser cookies down to mpv's ytdl-hook
 local base_opts="no-check-formats=,cookies-from-browser=$PREF_BROWSER"
 local raw_opts="$base_opts"
 [[ -n "$format_arg" ]] && raw_opts="format=$format_arg,$raw_opts"

 local max_retries="${PLAYBACK_MAX_RETRIES:-5}"
 local retry=0
 local mpv_log
 mpv_log="$(mktemp /tmp/keroro-search-mpv-XXXXXX.log)"

 while [ $retry -lt $max_retries ]; do
   mpv --no-terminal --msg-level=all=v --log-file="$mpv_log" --ytdl-raw-options="$raw_opts" "${extra_args[@]}" "$target_url" && { rm -f "$mpv_log"; return 0; }
   retry=$((retry+1))
   (( retry >= max_retries )) && break
   local sleep_time=2
   # if youtube or cdn is being stubborn, chill a bit longer
   if grep -qiE "403|forbidden" "$mpv_log" 2>/dev/null; then
     sleep_time=4
   fi
   echo -e "${Yellow}Playback failed, retrying ($retry/$max_retries)...${normal}"
   sleep "$sleep_time"
 done

 echo -e "${Red}Playback failed after $max_retries attempts. Relevant log lines:${normal}"
 { grep -iE "error|failed|ytdl_hook|pot|token|403|forbidden|sign in|bot" "$mpv_log" | tail -n 30; } || tail -n 30 "$mpv_log"
 cp "$mpv_log" "${mpv_log}.bak" 2>/dev/null
 rm -f "$mpv_log"
 echo -e "${Gray}(full log kept at ${mpv_log}.bak) Press any key to continue...${normal}"
 read -N 1 -s
 return 1
}

function copy_to_clipboard() {
    if [[ -n "$WAYLAND_DISPLAY" ]]; then
        command -v wl-copy >/dev/null && { echo "$1" | wl-copy; return 0; }
    fi
    if [[ -n "$DISPLAY" ]]; then
        command -v xclip >/dev/null && { echo "$1" | xclip -sel clip; return 0; }
        command -v xsel >/dev/null && { echo "$1" | xsel --clipboard --input; return 0; }
    fi
    command -v pbcopy >/dev/null && { echo "$1" | pbcopy; return 0; }
    return 1
}

# handles (@name) don't work under /channel/ on yt, so format accordingly
function get_channel_browser_url() {
    local cid="$1"
    if [[ "$cid" == "@"* ]]; then
        echo "https://www.youtube.com/$cid"
    elif [[ -n "$cid" && "$cid" != "null" ]]; then
        echo "https://www.youtube.com/channel/$cid"
    else
        echo "https://www.youtube.com"
    fi
}

function setup_cache_directories() {
    mkdir -p "$HOME/.cache/keroro-search/history"
    mkdir -p "$HOME/.cache/keroro-search/json"
    mkdir -p "$HOME/.cache/keroro-search/search/channels"
    mkdir -p "$HOME/.cache/keroro-search/search/video"
    mkdir -p "$HOME/.cache/keroro-search/jpg"
    mkdir -p "$HOME/.cache/keroro-search/subscriptions/jpg"
    mkdir -p "$HOME/.cache/keroro-search/comments"
    mkdir -p "$HOME/.cache/keroro-search/playlists"
    touch "$HOME/.cache/keroro-search/subscriptions/subscriptions.txt"
    touch "$HOME/.cache/keroro-search/history/watch_history.txt"
    touch "$HOME/.cache/keroro-search/history/search_history.txt"
    touch "$HOME/.cache/keroro-search/history/liked.txt"
    touch "$HOME/.cache/keroro-search/playlists/saved_playlists.txt"
    # Auto-delete search caches older than 7 day 
    find "$HOME/.cache/keroro-search/json" -maxdepth 1 -name "search-*.json" -mtime +7 -delete 2>/dev/null
    # Auto-delete feed caches older than 6 hours; notifications refresh manually.
    find "$HOME/.cache/keroro-search/json" -maxdepth 1 -name "feed-*.json" ! -name "feed-notifications.json" -mmin +360 -delete 2>/dev/null
}

function load_config() {

 setup_cache_directories

 if [[ -e "$HOME/.config/keroro-search/keroro-search.conf" ]]
 then
  BANNED_KEYWORDS=()
  source "$HOME/.config/keroro-search/keroro-search.conf"
  load_colors

  if [[ -z "$USE_NERD_FONTS" ]]; then USE_NERD_FONTS="yes"; fi
  if [ "$USE_NERD_FONTS" = "yes" ]; then
    # Nerd Font Icons
    ICON_NOTIFICATIONS="󰂚 "
    ICON_FEED="󰗃 "; ICON_ALGORITHM="󰌶 "; ICON_TRENDING=" "; ICON_SEARCH=" "; ICON_REPEAT=" "; ICON_CHANNEL="󰑈 "; ICON_LIKED=" "; ICON_HISTORY=" "; ICON_SEARCH_HISTORY="󱘢 "; ICON_MISC=" "; ICON_QUIT="󰈆 "; ICON_PREFERENCES=" "; ICON_UPDATE=" "; ICON_LIKE=" "; ICON_UNLIKE=" "; ICON_IMPORT=" "; ICON_SUBSCRIBE="󰗃 "; ICON_UNSUBSCRIBE="󰗼 "; ICON_CLEAR=" "; ICON_BACK="󰌍 "; ICON_PLAY="󰎁 "; ICON_PLAY_AUDIO="󰎄 "; ICON_DOWNLOAD=" "; ICON_BROWSER="󰖟 "; ICON_LINK=" "; ICON_MAIN_MENU="󰋞 "; ICON_NO_FILTER="󰗢 "; ICON_DUR_S="󰔟 "; ICON_DUR_M="󰔣 "; ICON_DUR_L="󰔞 "; ICON_PLAYLIST="󰥴 "; ICON_SELECT_VIDEO=" "; ICON_INFO=" "; ICON_SAVE=" ";
  else
    # Emoji Fallbacks
    ICON_NOTIFICATIONS="🔔 "
    ICON_FEED="📡 "; ICON_ALGORITHM="🧠 "; ICON_TRENDING="🔥 "; ICON_SEARCH="🔎 "; ICON_REPEAT="🔁 "; ICON_CHANNEL="📺 "; ICON_LIKED="👍 "; ICON_HISTORY="🕒 "; ICON_SEARCH_HISTORY="📜 "; ICON_MISC="⚙️ "; ICON_QUIT="🚪 "; ICON_PREFERENCES="🔧 "; ICON_UPDATE="🔄 "; ICON_LIKE="👍 "; ICON_UNLIKE="👎 "; ICON_IMPORT="📥 "; ICON_SUBSCRIBE="➕ "; ICON_UNSUBSCRIBE="➖ "; ICON_CLEAR="🗑  "; ICON_BACK="🔙 "; ICON_PLAY="▶️  "; ICON_PLAY_AUDIO="🎵 "; ICON_DOWNLOAD="📥 "; ICON_BROWSER="🌐 "; ICON_LINK="🔗 "; ICON_MAIN_MENU="🏠 "; ICON_NO_FILTER="🚫 "; ICON_DUR_S="🍬 "; ICON_DUR_M="🍿 "; ICON_DUR_L="🍕 "; ICON_PLAYLIST="📼 "; ICON_SELECT_VIDEO="🎬 "; ICON_INFO="💡 "; ICON_SAVE="💾 ";
  fi

  if [[ $LIST_LENGTH -gt 99 ]];then LIST_LENGTH=99;fi;
function run_fzf() {
  local prompt="$1"
  shift
  fzf --ansi --cycle --print-query --preview-window=0 --reverse \
      --tiebreak=begin --border=rounded +m --info=hidden \
      --header-first --prompt="$prompt" "$@"
}

  PREF_SELECTOR="fzf --ansi --cycle --print-query --preview-window=0 --reverse --tiebreak=begin --border=rounded +m --info=hidden --header-first --prompt=";
 else
  notify 9000 "$SHARE_DIR"/freetube.png "Exiting keroro-search"
  echo -e "\e[31mConfigurations not loaded correctly.Please make sure that:\n- You have installed the script correctly using the install.sh.\n- All the variables have assigned acceptable values.$normal"
  exit
 fi
}

function select_duration_filter ()
{
 local duration_prompt
 duration_prompt="$(echo -e "${Cyan}${ICON_NO_FILTER}${normal} Any Duration\n${Cyan}${ICON_DUR_S}${normal} Duration up to 4 mins\n${Cyan}${ICON_DUR_M}${normal} Duration between 4 and 20 mins\n${Cyan}${ICON_DUR_L}${normal} Duration longer than 20 mins\n${Red}${ICON_MAIN_MENU}${normal} Back to Main Menu"| run_fzf "Step 1: Select Duration ")";

    if [[ -z "$duration_prompt" ]] || [[ "$duration_prompt" == *"Back to Main Menu"* ]]; then
        echo "back"
        return
    fi

    case "$duration_prompt" in
        *"Any Duration"*) echo "any" ;;
        *"up to 4 mins"*) echo "short" ;;
        *"between 4 and 20 mins"*) echo "medium" ;;
        *"longer than 20 mins"*) echo "long" ;;
        *) echo "any" ;;
    esac
}

function select_sort_order ()
{
    local sort_prompt
    sort_prompt="$(echo -e "${Green}${ICON_SEARCH}${normal} Sort by Relevance\n${Green}${ICON_HISTORY}${normal} Sort by Upload Date\n${Green}${ICON_TRENDING}${normal} Sort by View Count\n${Green}${ICON_LIKED}${normal} Sort by Rating\n${Red}${ICON_MAIN_MENU}${normal} Back to Main Menu"| run_fzf "Step 2: Select Sort Order ")"

    if [[ -z "$sort_prompt" ]] || [[ "$sort_prompt" == *"Back to Main Menu"* ]]; then
        echo "back"
        return
    fi

    case "$sort_prompt" in
        *"Sort by Relevance"*) echo "relevance" ;;
        *"Sort by Upload Date"*) echo "date" ;;
        *"Sort by View Count"*) echo "views" ;;
        *"Sort by Rating"*) echo "rating" ;;
        *) echo "relevance" ;;
    esac
}

function new_subscription ()
{
  C=${C// /+};C=${C//\'/%27};
  repeat_channel_search=1;
  ITEM=1;
  FEED="/results?search_query="$C"&sp=EgIQAg%253D%253D";
  while [ $repeat_channel_search -eq 1 ];
  do fzf_header="$(echo ${FEED^^}|sed 's/&SP=.*$//;s/^.*SEARCH_QUERY=/search: /;s/[\/\?=&+]/ /g') channels: $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";
  ITEM0=$ITEM;
  echo -e "${Gray}Downloading $FEED...${normal}";
  echo -e "$db\n$ITEM\n$ITEM0\n$FEED\n$fzf_header">$HOME/.cache/keroro-search/history/last_action.txt;
  yt-dlp --cookies-from-browser $PREF_BROWSER --flat-playlist --playlist-start $ITEM --playlist-end $(($ITEM + $(($LIST_LENGTH - 1)))) -j "https://www.youtube.com$FEED">$HOME/.cache/keroro-search/json/channel_search.json
  echo -e "${Gray}Completed $FEED${normal}";

  jq -r '.channel_id // .id // .uploader_id // empty' $HOME/.cache/keroro-search/json/channel_search.json>$HOME/.cache/keroro-search/search/channels/ids.txt;
  jq '.title' $HOME/.cache/keroro-search/json/channel_search.json|sed 's/"//g'>$HOME/.cache/keroro-search/search/channels/titles.txt;
  jq '.description' $HOME/.cache/keroro-search/json/channel_search.json|sed 's/"//g'>$HOME/.cache/keroro-search/search/channels/descriptions.txt;
  jq '.channel_follower_count' $HOME/.cache/keroro-search/json/channel_search.json|sed 's/"//g'>$HOME/.cache/keroro-search/search/channels/subscribers.txt;
  jq '.thumbnails[1].url' $HOME/.cache/keroro-search/json/channel_search.json|sed 's/"//g'>$HOME/.cache/keroro-search/search/channels/img_urls.txt;

  cat /dev/null>$HOME/.cache/keroro-search/search/channels/thumbnails.txt;
  i=1;
   while [ $i -le $(cat $HOME/.cache/keroro-search/search/channels/ids.txt|wc -l) ];
   do  echo "url = \"https:""$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/img_urls.txt)\"">>$HOME/.cache/keroro-search/search/channels/thumbnails.txt;
   echo "output = \"$HOME/.cache/keroro-search/jpg/$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt).jpg\"">>$HOME/.cache/keroro-search/search/channels/thumbnails.txt;
   ((i++));
  done;
  echo -e "${Gray}Downloading channel thumbnails...${normal}";
  curl -s -K $HOME/.cache/keroro-search/search/channels/thumbnails.txt  2>/dev/null&echo -e "${Gray}Background downloading channel thumbnails...${normal}";
  if [ $ITEM -gt 1 ];then echo -e "${Yellow}Previous Page${normal}">>$HOME/.cache/keroro-search/search/channels/titles.txt;fi;
  if [ $(cat $HOME/.cache/keroro-search/search/channels/ids.txt|wc -l) -ge $LIST_LENGTH ];then echo -e "${Green}Next Page${normal}">>$HOME/.cache/keroro-search/search/channels/titles.txt;fi;
  echo -e "${Red}Abort Selection${normal}">>$HOME/.cache/keroro-search/search/channels/titles.txt;

  CHAN=" $(cat -n $HOME/.cache/keroro-search/search/channels/titles.txt|sed 's/^. *//g' |fzf\
  --info=hidden \
  --layout=reverse \
  --ansi \
  --height=100% \
  --prompt="Select Channel: " \
  --header="$fzf_header" \
  --preview-window=left,50%\
  --bind=right:accept \
  --expect=shift-left,shift-right\
  --tabstop=1 \
  --no-margin  \
  +m \
  -i \
  --exact --cycle \
  --preview='hght=$(($FZF_PREVIEW_COLUMNS /3));\
  if [[ "$IMAGE_SUPPORT" == "kitty" ]];then clear_image;fi;\
  i=$(echo {}|sed "s/\\t.*$//g");\
  echo $i>$HOME/.cache/keroro-search/search/channels/index.txt;\
  if [[ "$IMAGE_SUPPORT" == "ueberz"* ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
  if [[ "$IMAGE_SUPPORT" == "kitty" ]]&&[[ $kitty_version -le 21 ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
  TITLE_WITH_COLOR="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/titles.txt)";\
  TITLE=$(echo "$TITLE_WITH_COLOR" | sed "s/\x1b\[[0-9;]*m//g");\
  if [[ "$TITLE" == "Previous Page" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght  "$SHARE_DIR"/previous.png;\
  elif [[ "$TITLE" == "Next Page" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght  "$SHARE_DIR"/next.png;\
  elif [[ "$TITLE" == "Abort Selection" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght  "$SHARE_DIR"/abort.png;\
  else draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght  "$HOME""/.cache/keroro-search/jpg/""$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt)"".jpg";fi;\
  ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
  echo -e "\n\e[33m$TITLE_WITH_COLOR\e[m"|fold -w $FZF_PREVIEW_COLUMNS -s;\
   if [[ $TITLE != "Abort Selection" ]]&&[[ $TITLE != "Next Page" ]]&&[[ $TITLE != "Previous Page" ]];\
   then SUBS="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/subscribers.txt)";\
  echo -e "\n\e[32mSubscribers: \e[36m$SUBS\e[m";\
  ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
  DESCRIPTION="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/descriptions.txt)";\
  echo -e "\n\x1b[38;5;250m$DESCRIPTION\e[m"|fold -w $FZF_PREVIEW_COLUMNS -s; \
  fi;')";
  clear_image;
  i=$(cat $HOME/.cache/keroro-search/search/channels/index.txt);
  NAME=$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/titles.txt);
  NAME=$(echo "$NAME" | sed 's/\x1b\[[0-9;]*m//g');
  if [[ $CHAN == " " ]]; then echo "ABORT!"; NAME="Abort Selection";clear;fi;
  echo -e "${Gray}Channel Selected: $NAME${normal}";
  if [ $ITEM  -ge $LIST_LENGTH ]&&[[ $CHAN == *"shift-left"* ]]; then NAME="Previous Page";fi;
  if [ $ITEM  -le $LIST_LENGTH ]&&[[ $CHAN == *"shift-left"* ]]; then NAME="Abort Selection";fi;
  #if [[ -n $PREVIOUS_PAGE ]]&&[[ $CHAN == *"shift-left"* ]]; then NAME="Previous Page";fi;
  if [[ $CHAN == *"shift-right"* ]]; then NAME="Next Page";fi;
  if [[ $NAME == "Next Page" ]];then ITEM=$(($ITEM + $LIST_LENGTH));fi;
  if [[ $NAME == "Previous Page" ]];then ITEM=$(($ITEM - $LIST_LENGTH));fi;
  if [[ $NAME == "Abort Selection" ]];then repeat_channel_search=0;fi;
  if [[ "$NAME" != "Abort Selection" ]]&&[[ "$NAME" != "Next Page" ]]&&[[ "$NAME" != "Previous Page" ]];
  then SUB_URL="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt)";
   repeat_channel_search=0;
   # don't write bogus null IDs into subscriptions.txt
   if [[ -z "$SUB_URL" || "$SUB_URL" == "null" ]]; then
     notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "❌ Missing channel ID for $NAME";
     continue
   fi
   echo -e " ${Green}You will subscribe to this channel:\n${Yellow}$NAME${normal}\nProceed?(Y/y)"; read -N 1 pr;echo -e "\n";
   if [[ $pr == Y ]] || [[ $pr == y ]];
   then  notification_img="$HOME/.cache/keroro-search/jpg/""$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt)"".jpg";
    if [ -n "$(grep -iF "$SUB_URL" $HOME/.cache/keroro-search/subscriptions/subscriptions.txt)" ];
    then notify $NOTIFICATION_DURATION "$notification_img" "You are already subscribed to $NAME ";
    else echo "$SUB_URL"" ""$NAME">>$HOME/.cache/keroro-search/subscriptions/subscriptions.txt;
     notify $NOTIFICATION_DURATION "$notification_img" "You have subscribed to $NAME ";
     mv "$notification_img" $HOME/.cache/keroro-search/subscriptions/jpg/"$SUB_URL.jpg";
     echo -e "${Red}NOTICE: ${Yellow}In order for this action to take effect in YouTube, you need to subscribe manually from a browser as well.\nDo you want to do it now? (Y/y)${normal}"|fold -w 75 -s;
     read -N 1 pr2;echo -e "\n";
     if [[ $pr2 == Y ]] || [[ $pr2 == y ]];then
        target_chan_url="$(get_channel_browser_url "$SUB_URL")"
        $LINK_BROWSER "$target_chan_url" &
        echo "Opened $LINK_BROWSER"
     fi;
    fi;
   fi;
  fi;
  done;
}

function channel_feed ()
{
  if [[ -z "$P" || "$P" == "null" ]]; then
    echo -e "${Red}Invalid channel ID ($P); can't load this channel feed.${normal}"
    notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "❌ Invalid channel ID for ${channel_name:-channel}"
    sleep "$TERMINAL_MESSAGE_DURATION"
    return 1
  fi
  big_loop=1;
   ITEM=1;
   ITEM0=$ITEM;
   if [[ "$P" == "@"* ]];then FEED="/""$P""/videos";else FEED="/channel/""$P""/videos";fi
   while [ $big_loop -eq 1 ];
   do fzf_header="${ICON_CHANNEL} channel: "$channel_name"  videos $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";
   get_feed_json;
   get_data;
   small_loop=1;
   while [ $small_loop -eq 1 ];
   do select_video ;
    if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
    if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
    if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
   done;
  done;
}

# Keep the original row number hidden so identical titles remain distinct.
function select_saved_video () {
 local file=$1 prompt=$2 back=$3 choice idx row
 local -a records
 local saved_video_pattern=' (https?://[^ ]+) (.*)$' prefix
 mapfile -t records < "$file" || return 1
 choice=$({
   printf 'back\t%b Back to %s%b\n' "${Cyan}${ICON_BACK}${Red}" "$back" "$normal"
   for ((idx=${#records[@]}-1; idx>=0; idx--)); do
     row=${records[idx]}
     if [[ $row =~ $saved_video_pattern ]]; then
       prefix=${row%"${BASH_REMATCH[0]}"}
       printf '%s\t%s  ·  %s\n' "$idx" "${BASH_REMATCH[2]}" "${prefix#* }"
     fi
   done
 } | run_fzf "$prompt" --no-print-query --delimiter=$'\t' --with-nth=2..) || return 1
 idx=${choice%%$'\t'*}
 [[ $idx =~ ^[0-9]+$ ]] || return 1
 saved_line=$((idx+1))
 saved_row=${records[idx]}
 [[ $saved_row =~ $saved_video_pattern ]] || return 1
 prefix=${saved_row%"${BASH_REMATCH[0]}"}
 channel_id=${prefix%% *}
 channel_name=${prefix#* }
 play_now=${BASH_REMATCH[1]}
 TITLE=${BASH_REMATCH[2]}
}

function video_is_liked () {
 awk -v url="$1" '{
   for (i=1; i<=NF; i++) if ($i ~ /^https?:\/\//) {
     if ($i == url) { found=1; exit }
     break
   }
 } END { exit !found }' "$HOME/.cache/keroro-search/history/liked.txt"
}

function like_video () {
 local TITLE channel_id channel_name play_now saved_row saved_line alv
 select_saved_video "$HOME/.cache/keroro-search/history/watch_history.txt" "❤️ Select video to like " "Miscellaneous Menu" || return 0
 printf '❤️ Add\n%b%s%b\nto Liked Videos?(Y/y)\n' "$Yellow" "$TITLE" "$normal"
 read -N 1 alv
 echo
 if [[ $alv == [Yy] ]]; then
   if video_is_liked "$play_now"; then
     notify "$NOTIFICATION_DURATION" "$SHARE_DIR/freetube.png" "❤️ Video already added to Liked Videos."
   else
     printf '%s\n' "$saved_row" >> "$HOME/.cache/keroro-search/history/liked.txt" || return 1
     notify "$NOTIFICATION_DURATION" "$SHARE_DIR/freetube.png" "❤️ Video added to Liked Videos."
   fi
 fi
}

function unlike_video () {
 local TITLE channel_id channel_name play_now saved_row saved_line uv
 local file="$HOME/.cache/keroro-search/history/liked.txt"
 select_saved_video "$file" "❌ Select video to unlike " "Miscellaneous Menu" || return 0
 printf '%bUnlike video\n%b%s?%b\n(Y/y)\n' "$Red$bold" "$Yellow" "$TITLE" "$normal"
 read -N 1 uv
 echo
 if [[ $uv == [Yy] ]]; then
   if [[ $(sed -n "${saved_line}p" "$file") != "$saved_row" ]]; then
     echo "Liked videos changed. Please select again." >&2
     return 1
   fi
   sed -i "${saved_line}d" "$file" || return 1
   notify "$NOTIFICATION_DURATION" "$SHARE_DIR/freetube.png" "❌ You have unliked $TITLE"
 fi
}

function import_subscriptions()
{
 echo -e "${Red}Your keroro-search subscriptions will be synced with your YouTube ones.Before initializing this function, make sure you are logged in in your YT account, and you have set up your preferred browser.\nProceed? (Y/y)${normal}"|fold -w 75 -s;
 read -N 1 impsub ;echo -e "\n";
 if [[ $impsub == "Y" ]] || [[ $impsub == "y" ]];
 then  echo -e "${Gray}Downloading subscriptions data...${normal}";
  new_subs=subscriptions_$(date +%F).json;
  if ! yt-dlp --cookies-from-browser $PREF_BROWSER --flat-playlist -j "https://www.youtube.com/feed/channels">$HOME/.cache/keroro-search/json/$new_subs \
     || ! jq -e -s 'any(.[]; (.id // "") != "")' $HOME/.cache/keroro-search/json/$new_subs >/dev/null 2>&1;
  then
   rm -f $HOME/.cache/keroro-search/json/$new_subs;
   echo -e "${Red}Import failed or returned no channels. Your subscriptions were not changed.\nPress any key to continue.${normal}";
   read -N 1 -s;clear;
   return 1;
  fi;
  echo -e "${Green}Download Complete.${normal}";
  jq -r '.id // empty' $HOME/.cache/keroro-search/json/$new_subs > $HOME/.cache/keroro-search/search/channels/channel_ids.txt;
  jq -r '.title // empty' $HOME/.cache/keroro-search/json/$new_subs > $HOME/.cache/keroro-search/search/channels/channel_names.txt;
  jq -r '(.thumbnails[1].url // .thumbnails[0].url // .avatar // empty)' $HOME/.cache/keroro-search/json/$new_subs > $HOME/.cache/keroro-search/search/channels/image_urls.txt;
  cat /dev/null>$HOME/.cache/keroro-search/search/channels/thumbnails.txt;
  # Build the new list separately; replace the old one only after it is complete.
  local subs_file="$HOME/.cache/keroro-search/subscriptions/subscriptions.txt"
  local backup_file="$HOME/.cache/keroro-search/subscriptions/subscriptions-$(date +%F_%H%M%S).bak.txt"
  cat /dev/null>"$subs_file.tmp";
  i=1;
  while [ $i -le $(cat $HOME/.cache/keroro-search/search/channels/channel_ids.txt|wc -l) ];
  do echo "$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/channel_ids.txt) $(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/channel_names.txt)">>"$subs_file.tmp";
   img_path="$HOME/.cache/keroro-search/subscriptions/jpg/$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/channel_ids.txt).jpg";
   if [ ! -f  "$img_path" ];
   then
    img_url="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/image_urls.txt)"
    if [[ -n "$img_url" && "$img_url" != "null" ]]; then
     if [[ "$img_url" == "//"* ]]; then img_url="https:$img_url"; fi
     if [[ "$img_url" != "http"* ]]; then img_url="https:$img_url"; fi
     echo "url = \"$img_url\"">>$HOME/.cache/keroro-search/search/channels/thumbnails.txt;
     echo "output = \"$img_path\"">>$HOME/.cache/keroro-search/search/channels/thumbnails.txt;
    fi
   fi;
   ((i++));
  done;
  if ! { cp "$subs_file" "$backup_file" && mv "$subs_file.tmp" "$subs_file"; };
  then
   echo -e "${Red}Could not save the new list. Press any key to continue.${normal}";
   read -N 1 -s;clear;
   return 1;
  fi;
  echo -e "${Gray}Downloading thumbnails...${normal}";
  curl -s -K $HOME/.cache/keroro-search/search/channels/thumbnails.txt 2>/dev/null;
  echo -e "${Gray}Thumbnail download complete.${normal}";
  echo -e "${Green}Your keroro-search subscriptions are now updated.\nA backup copy of your old subscriptions is kept in\n${Yellow}$backup_file${normal}\n${Green}Press any key to continue: ${normal}";
  read -N 1  imp2;clear;mv $HOME/.cache/keroro-search/json/$new_subs $HOME/.local/share/Trash/files/;
 fi;
}

function draw_line(){
 ll=1; echo -ne $1; while [ $ll -le $cols ];do echo -n -e "─";((ll++));done;echo  -e "$normal"
}

function print_mpv_video_shortcuts()
{
 if [[ "$SHOW_MPV_KEYBINDINGS" == 'yes' ]]
 then
  draw_line "${Gray}"
  echo -e "\n${Yellow}${bold}SHORTCUTS${normal}\n"
  echo -e "  ${Gray}╭─────┬──────────╮ ╭─────┬─────────────╮";
  echo -e "  ${Gray}│${Magenta}${bold}  ␣  ${Gray}│${normal}${Cyan}    Pause ${Gray}│ │${Magenta}${bold}  f  ${Gray}│${normal}${Cyan}  Fullscreen ${Gray}│";
  echo -e "  ${Gray}├─────┼──────────┤ ├─────┼─────────────┤";
  echo -e "  ${Gray}│${Magenta}${bold} 9 0 ${Gray}│${normal}${Cyan}   Volume ${Gray}│ │${Magenta}${bold} [ ] ${Gray}│${normal}${Cyan}  Play Speed ${Gray}│";
  echo -e "  ${Gray}├─────┼──────────┤ ├─────┼─────────────┤";
  echo -e "  ${Gray}│${Magenta}${bold}  m  ${Gray}│${normal}${Cyan}     Mute ${Gray}│ │${Magenta}${bold} 1 2 ${Gray}│${normal}${Cyan}    Contrast ${Gray}│";
  echo -e "  ${Gray}├─────┼──────────┤ ├─────┼─────────────┤";
  echo -e "  ${Gray}│${Magenta}${bold} ← → ${Gray}│${normal}${Cyan} Skip 10\"${Gray} │ │${Magenta}${bold} 3 4 ${Gray}│${normal}${Cyan}  Brightness${Gray} │";
  echo -e "  ${Gray}├─────┼──────────┤ ├─────┼─────────────┤";
  echo -e "  ${Gray}│${Magenta}${bold} ↑ ↓ ${Gray}│${normal}${Cyan} Skip 60\"${Gray} │ │${Magenta}${bold} 7 8 ${Gray}│${normal}${Cyan}  Saturation${Gray} │";
  echo -e "  ${Gray}├─────┼──────────┤ ├─────┼─────────────┤";
  echo -e "  ${Gray}│${Magenta}${bold} , . ${Gray}│${normal}${Cyan}    Frame ${Gray}│ │${Magenta}${bold}  q  ${Gray}│${normal}${Red}        Quit ${Gray}│";
  echo -e "  ${Gray}╰─────┴──────────╯ ╰─────┴─────────────╯";
 fi
}

function search_filter ()
{
  duration_choice=$(select_duration_filter)
  if [[ "$duration_choice" == "back" ]]; then
    FILTER=""
    FILT_PROMPT="Search"
    YTDLP_SORT_ARG=""
    return
  fi

  sort_choice=$(select_sort_order)
  if [[ "$sort_choice" == "back" ]]; then
    FILTER=""
    FILT_PROMPT="Search"
    YTDLP_SORT_ARG=""
    return
  fi

  case "$duration_choice" in
    "any")
      case "$sort_choice" in
        "relevance") FILTER="&sp=EgQQARgE"; YTDLP_SORT_ARG="";;
        "date")      FILTER="&sp=CAISAhAB"; YTDLP_SORT_ARG="date";;
        "views")     FILTER="&sp=CAMSAhAB"; YTDLP_SORT_ARG="";;
        "rating")    FILTER="&sp=CAESAhAB"; YTDLP_SORT_ARG="";;
      esac ;;
    "short")
      YTDLP_MATCH_FILTER_ARG="duration <= 240"
      case "$sort_choice" in
        "relevance") FILTER="&sp=EgQQARgB"; YTDLP_SORT_ARG="";;
        "date")      FILTER="&sp=CAISBEgQQARgB"; YTDLP_SORT_ARG="date";;
        "views")     FILTER="&sp=CAMSBEgQQARgB"; YTDLP_SORT_ARG="";;
        "rating")    FILTER="&sp=CAESBEgQQARgB"; YTDLP_SORT_ARG="";;
      esac ;;
    "medium")
      YTDLP_MATCH_FILTER_ARG="duration >= 240 & duration <= 1200"
      case "$sort_choice" in
        "relevance") FILTER="&sp=EgQQARgD"; YTDLP_SORT_ARG="";;
        "date")      FILTER="&sp=CAISBEgQQARgD"; YTDLP_SORT_ARG="date";;
        "views")     FILTER="&sp=CAMSBEgQQARgD"; YTDLP_SORT_ARG="";;
        "rating")    FILTER="&sp=CAESBEgQQARgD"; YTDLP_SORT_ARG="";;
      esac ;;
    "long")
      YTDLP_MATCH_FILTER_ARG="duration > 1200"
      case "$sort_choice" in
        "relevance") FILTER="&sp=EgQQARgC"; YTDLP_SORT_ARG="";;
        "date")      FILTER="&sp=CAISBEgQQARgC"; YTDLP_SORT_ARG="date";;
        "views")     FILTER="&sp=CAMSBEgQQARgC"; YTDLP_SORT_ARG="";;
        "rating")    FILTER="&sp=CAESBEgQQARgC"; YTDLP_SORT_ARG="";;
      esac ;;
  esac
  FILT_PROMPT="Search"
}

function misc_menu ()
{
 while [ "$db2" != "q" ] ;
 do fzf_output="$({ print_menu_banner; echo -e "${Cyan}${ICON_PREFERENCES}${normal}  ${Yellow}${bold}P${normal} ${Cyan}SET UP PREFERENCES\n${Cyan}${ICON_UPDATE}${normal}  ${Yellow}${bold}Y${normal} ${Cyan}UPDATE yt-dlp\n${Red}${ICON_LIKE}${normal}  ${Yellow}${bold}l${normal} ${Red}LIKE a video\n${Red}${ICON_UNLIKE}${normal}  ${Yellow}${bold}L${normal} ${Red}UNLIKE a video\n${Green}${ICON_IMPORT}${normal}  ${Yellow}${bold}I${normal} ${Green}Import subscriptions from YouTube\n${Green}${ICON_SUBSCRIBE}${normal}  ${Yellow}${bold}n${normal} ${Green}Subscribe to a new channel\n${Green}${ICON_UNSUBSCRIBE}${normal}  ${Yellow}${bold}u${normal} ${Green}Unsubscribe from a channel\n${Magenta}${ICON_CLEAR}${normal}  ${Yellow}${bold}H${normal} ${Magenta}Clear watch history\n${Magenta}${ICON_CLEAR}${normal}  ${Yellow}${bold}S${normal} ${Magenta}Clear search history\n${Magenta}${ICON_CLEAR}${normal}  ${Yellow}${bold}T${normal} ${Magenta}Clear thumbnail cache\n${Cyan}${ICON_REPEAT}${normal}  ${Yellow}${bold}f${normal} ${Cyan}Refresh Subscription Feed Cache\n${Cyan}${ICON_REPEAT}${normal}  ${Yellow}${bold}y${normal} ${Cyan}Refresh Algorithm Feed Cache\n${Cyan}${ICON_REPEAT}${normal}  ${Yellow}${bold}N${normal} ${Cyan}Refresh Notifications\n${Cyan}${ICON_REPEAT}${normal}  ${Yellow}${bold}t${normal} ${Cyan}Refresh Playlist Cache\n${Cyan}${ICON_REPEAT}${normal}  ${Yellow}${bold}s${normal} ${Cyan}Refresh Search Cache\n${Cyan}${ICON_BACK}${normal}  ${Yellow}${bold}q${normal} ${Cyan}Back to Main Menu"; } | fzf \
--preview-window=0 \
--disabled \
--reverse \
--ansi \
--tiebreak=begin \
 --border=rounded \
 +i \
 +m \
 --nth=2.. \
 --info=hidden \
 --header-lines=5 \
 --prompt="Enter:" \
 --header-first --cycle  \
 --expect=A,B,C,D,E,F,G,H,I,J,K,L,M,N,O,P,Q,R,S,T,U,V,W,X,Y,Z,a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,r,s,t,u,v,w,x,y,z,1,2,3,4,5,6,7,8,9,0,enter )";
   
   if [[ -z "$fzf_output" ]]; then
     db2="q"
     continue
   fi

   key_press=$(echo "$fzf_output" | head -n 1)
   if [[ "$key_press" == "enter" ]]; then
     db2=$(echo "$fzf_output" | sed -n '2p' | awk '{print $2}')
   else
     db2=$key_press
   fi
  case $db2 in
   "P") "$PREF_EDITOR" $HOME/.config/keroro-search/keroro-search.conf;load_config;if [[ $IMAGE_SUPPORT == "ueberzugpp" ]];then trap exit_upp  HUP INT QUIT TERM EXIT ABRT ;clean_upp; fi;clear_image;
   ;;
   "Y") clear;
       update_choice=$(printf "Update with pip\nUpdate with yt-dlp -U\nCancel" | run_fzf "Select update method: " | xargs)
       if [[ "$update_choice" == "Update with pip" ]]; then
           echo "Updating with pip..."
           python3 -m pip install -U "yt-dlp[default]";
           echo -e "\nUpdate complete. Press any key to return."; read -N 1;
       elif [[ "$update_choice" == "Update with yt-dlp -U" ]]; then
           echo "Updating with 'yt-dlp -U'..."
           yt-dlp -U;
           echo -e "\nUpdate complete. Press any key to return."; read -N 1;
       fi
   ;;
   "I") clear;
      import_subscriptions;
   ;;
   "n") clear;
      echo -e "🔎 Enter keyword/keyphrase for a channel to search for: \n\n";
      read  C;
      if [[ -z "$C" ]];
      then empty_query;
      else new_subscription;
      fi;
     ;;
     "u") clear;U="$(cat $HOME/.cache/keroro-search/subscriptions/subscriptions.txt|cut -d' ' -f2-| run_fzf "❌ Unsubscribe from channel ")";
        if [[ -z "$U" ]]; then empty_query;
        else echo "$U";
        echo -e "${Red}${bold}Unsubscribe from this channel:\n"${Yellow}$U"${normal}\nProceed? (Y/y))";
         read -N 1 uc;echo -e "\n";
         if [[ $uc == Y ]] || [[ $uc == y ]];
         then notification_img=""$SHARE_DIR"/freetube.png";
          grep -vF "$U" $HOME/.cache/keroro-search/subscriptions/subscriptions.txt > $HOME/.cache/keroro-search/subscriptions/subscriptions.tmp && mv $HOME/.cache/keroro-search/subscriptions/subscriptions.tmp $HOME/.cache/keroro-search/subscriptions/subscriptions.txt;
          echo -e "${Green}${bold}Unsubscribed from $U ]${normal}";
          notify $NOTIFICATION_DURATION "$notification_img" "You have unsubscribed from $U";
          echo -e "${Red}${bold}NOTICE: ${Yellow}${bold}In order for this action to take effect in YouTube, you need to unsubscribe manually from a browser as well.\nDo you want to do it now? (Y/y)${normal}"|fold -w 75 -s;
          read -N 1 uc2;echo -e "\n";
          if [[ $uc2 == Y ]] || [[ $uc2 == y ]];then $LINK_BROWSER "https://www.youtube.com/feed/channels"&echo "Opened $PREF_BROWSER";fi;
         fi;
        fi;uc="";uc2="";
   ;;
   "H") clear;echo -e "${Green}Clear ${Yellow}${bold}watch history?${normal}(Y/y))";
      read -N 1 cwh;echo -e "\n";
      if [[ $cwh == Y ]] || [[ $cwh == y ]];
      then cat /dev/null > $HOME/.cache/keroro-search/history/watch_history.txt;
       notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Watch history cleared.";
      fi;cwh="";
   ;;
   "S") clear;echo -e "${Green}Clear ${Yellow}${bold}search history?${normal}(Y/y))";
      read -N 1 csh;echo -e "\n";
      if [[ $csh == Y ]] || [[ $csh == y ]];
      then cat /dev/null > $HOME/.cache/keroro-search/history/search_history.txt;
      notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Search history cleared.";
      fi;csh="";
   ;;
   "T") clear;echo -e "${Green}Clear ${Yellow}${bold}thumbnail cache?${normal}(Y/y))";
       read -N 1 ctc;echo -e "\n";
       if [[ $ctc == Y ]] || [[ $ctc == y ]];
       then gio trash $HOME/.cache/keroro-search/jpg/*.jpg 2>/dev/null || mv $HOME/.cache/keroro-search/jpg/* $HOME/.local/share/Trash/files/
       notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Thumbnail cache cleared.";
       fi;ctc="";
   ;;
   "f") clear;
       # clear sub feed cache
       feed_cache="$HOME/.cache/keroro-search/json/feed-_feed_subscriptions.json"
       if [ -f "$feed_cache" ]; then
           rm "$feed_cache"
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Subscription feed cache cleared."
       else
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No subscription feed cache found."
       fi
   ;;
   "y") clear;
       # delete the feed suggestions from algorithm
       algorithm_cache="$HOME/.cache/keroro-search/json/feed-algorithm.json"
       if [ -f "$algorithm_cache" ]; then
           rm "$algorithm_cache"
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Algorithm feed cache cleared."
       else
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No algorithm feed cache found."
       fi
   ;;
   "N") clear;
       if refresh_notifications_cache; then
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Notifications refreshed."
       else
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Could not refresh notifications; previous cache kept."
           echo -e "${Red}Could not refresh notifications. Press any key to continue.${normal}"
           read -N 1 -s
       fi
   ;;
   "t") clear;
       # get rid of all cached playlists
       cache_files_pattern="$HOME/.cache/keroro-search/json/playlist-*-p*.json"
       list_cache="$HOME/.cache/keroro-search/json/playlist_list.json"
       cleared=0
       if ls $cache_files_pattern 1> /dev/null 2>&1; then
           rm $cache_files_pattern
           cleared=1
       fi
       if [ -f "$list_cache" ]; then
           rm "$list_cache"
           cleared=1
       fi
       if [ $cleared -eq 1 ]; then
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Playlist caches cleared."
       else
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No playlist caches found."
       fi
   ;;
   "s") clear;
       # clear all search files so we get fresh queries
       search_cache_pattern="$HOME/.cache/keroro-search/json/search-*.json"
       if ls $search_cache_pattern 1> /dev/null 2>&1; then
           rm $search_cache_pattern
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Search caches cleared."
       else
           notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No search caches found."
       fi
   ;;
   "l") clear;like_video;
   ;;
   "L") clear; unlike_video
   ;;
   "q") clear;
   ;;
*)clear;echo -e "\n${Red}${ICON_QUIT}${normal} ${Yellow}${bold}$db${normal} is an invalid key, please try again.\n";sleep $TERMINAL_MESSAGE_DURATION;
   ;;
  esac
 done
 db2="";
}
################# UBERZUGPP ###################
function exit_upp () {
 db2="q"
 PLAY=" "
 db="q"
 CHAN=" "
 ueberzugpp cmd -s "$SOCKET" -a exit >/dev/null 2>&1
 #killall ueberzugpp>/dev/null 2>&1
# killall -9 -g keroro-search.sh>/dev/null 2>&1
 kill -9 $keroro_search_pid>/dev/null 2>&1
}

clean_upp() {
    ueberzugpp cmd -s "$SOCKET" -a exit>/dev/null 2>&1 && \
    ueberzugpp layer --no-stdin --silent \
        -o sixel \
        --pid-file /tmp/.keroro_search_upp
    UB_PID=$(cat /tmp/.keroro_search_upp)
    SOCKET=/tmp/ueberzugpp-"$UB_PID".socket
}

function draw_upp () {
    # args: $1=x $2=y $3=max-width $4=max-height $5=path
    # Fine-tuned for fzf --border=double alignment
    local offset_x=2    # shifts image slightly right (fixes left overlap)
    local offset_y=1    # optional, keeps vertical consistent
    local pad_right=2   # expands width to fill right gap

    local x=$(( ${1:-0} + offset_x ))
    local y=$(( ${2:-0} + offset_y ))
    local max_w=$(( ${3:-40} + pad_right ))
    local max_h=${4:-20}

    local img="$5"

    ueberzugpp cmd -s "$SOCKET" -i fzfpreview -a add \
        -x "$x" -y "$y" \
        --max-width "$max_w" \
        --max-height "$max_h" \
        -f "$img"
}

################# UBERZUG ######################
declare -r -x UEBERZUG_FIFO_KERORO_SEARCH="$(mktemp --dry-run )"
function start_ueberzug {
    mkfifo "${UEBERZUG_FIFO_KERORO_SEARCH}"
    <"${UEBERZUG_FIFO_KERORO_SEARCH}" \
        ueberzug layer --parser bash --silent &
    # prevent EOF
    3>"${UEBERZUG_FIFO_KERORO_SEARCH}" \
        exec
}

function finalise {
    3>&- \
        exec
    &>/dev/null \
        rm "${UEBERZUG_FIFO_KERORO_SEARCH}"
    &>/dev/null \
        kill $(jobs -p)
}
######################################################
function clear_image (){
 if [[ "$IMAGE_SUPPORT" == "kitty" ]];then kitty icat --transfer-mode file --clear 2>/dev/null;fi;
 if [[ "$IMAGE_SUPPORT" == "ueberzug" ]];then finalise;start_ueberzug;fi;
 if [[ "$IMAGE_SUPPORT" == "ueberzugpp" ]];then clean_upp;fi;
}

function draw_uber {
#sample draw_uber 35 35 90 3 /path/image.jpg
    >"${UEBERZUG_FIFO_KERORO_SEARCH}" declare -A -p cmd=( \
        [action]=add [identifier]="preview" \
        [x]="$1" [y]="$2" \
        [width]="$3" [height]="$4" \
        [scaler]=fit_contain [scaling_position_x]=10 [scaling_position_y]=10 \
        [path]="$5")
}

function thumbnail_is_image {
 [[ -s "$1" ]] || return 1
 local mime_type
 mime_type=$(file -b --mime-type -- "$1" 2>/dev/null) || return 1
 [[ "$mime_type" == image/* ]]
}

function wait_for_thumbnail {
 local attempt
 for ((attempt=0; attempt<15; attempt++)); do
   thumbnail_is_image "$1" && return 0
   sleep 0.2
 done
 thumbnail_is_image "$1"
}

# Each background shell inherits a snapshot of its page's queue.
function download_video_thumbnails (
 local dest tmp="" status
 exec 9>"$HOME/.cache/keroro-search/jpg/.download.lock" || return 1
 flock 9 || return 1
 trap '[[ -z "$tmp" ]] || rm -f -- "$tmp"' EXIT
 while (( $# >= 2 )); do
   dest=$1
   if ! thumbnail_is_image "$dest"; then
     tmp=$(mktemp "$dest.part.XXXXXX") || return 1
     if status=$(curl -q --silent --fail --max-time 15 --output "$tmp" --write-out '%{http_code}' -- "$2") &&
        thumbnail_is_image "$tmp"; then
       mv -f -- "$tmp" "$dest" || return 1
     else
       rm -f -- "$tmp"
       [[ "$status" == 429 ]] && return 1
     fi
     tmp=""
   fi
   shift 2
 done
 return 0
)

function print_centered_preview_text {
 local text="$1" color="${2:-}" line width padding
 printf '%s\n' "$text" | fold -s -w "$FZF_PREVIEW_COLUMNS" |
 while IFS= read -r line; do
   line=${line%"${line##*[![:space:]]}"}
   width=$(printf '%s\n' "$line" | wc -L)
   padding=$(( (FZF_PREVIEW_COLUMNS - width) / 2 ))
   printf '%*s%b%s\033[m\n' "$((padding > 0 ? padding : 0))" "" "$color" "$line"
 done
}

function draw_preview {
 #sample draw_preview 90 3 35 35 /path/image.jpg
 if [[ "$IMAGE_SUPPORT" == "kitty" ]]
 then
  if [[ $kitty_version -le 22 ]]
  then
   kitty icat  --transfer-mode file --place $3x$4@$1x$2 --scale-up   "$5"
  else
   kitty icat --clear --transfer-mode=stream --unicode-placeholder --stdin=no \
    --align=left --place="$3x$4@0x0" "$5" |
    LC_ALL=C awk -v width="$3" -v pixel=$'\U0010EEEE' '
      {
        gsub(/\r|\033[78]|\033\[[0-9;]*[CH]/, "")
        row = $0
        columns = gsub(pixel, "", row)
        if (columns) {
          left = int((width - columns) / 2)
          if (found_image) print previous_row
          previous_row = sprintf("%s%*s%s", prefix, (left > 0 ? left : 0), "", $0)
          prefix = ""
          found_image = 1
        } else if (!found_image) {
          prefix = prefix $0
        }
      }
      END {
        if (found_image) printf "%s\033[m\n", previous_row
      }'
  fi
 fi
# if [[ "$IMAGE_SUPPORT" == "kitty" ]];then kitty icat  --transfer-mode file --place $3x$4@$1x$2 --scale-up --unicode-placeholder  "$5";fi;
if [[ "$IMAGE_SUPPORT" == "ueberzugpp" ]]; then
    thumb_ratio=$(identify "$5" | awk '{print $3}')
    thumb_w="${thumb_ratio%x*}"
    thumb_h="${thumb_ratio##*x}"

    # scale proportionally within given geometry ($3 x $4)
    if [[ $thumb_w -ge $thumb_h ]]; then
        max_x="$3"
        max_h=$(($thumb_h * $max_x / $thumb_w))
    else
        max_h="$4"
        max_x=$(($thumb_w * $max_h / $thumb_h))
    fi

    draw_upp "$1" "$2" "$max_x" "$max_h" "$5"
fi;
 if [[ "$IMAGE_SUPPORT" == "ueberzug" ]];then draw_uber $1 $2 $3 $4 $5;fi;
 if [[ "$IMAGE_SUPPORT" == "chafa" ]];then chafa --format=symbols -c full -s  $3 $5;fi;
}

function get_search_cache_path ()
{
    # Build a safe filename from the feed url + filter
    local cache_key
    cache_key=$(echo "${FEED}${YTDLP_MATCH_FILTER_ARG}" | sed 's/[^a-zA-Z0-9]/_/g')
    echo "$HOME/.cache/keroro-search/json/search-${cache_key}.json"
}

function get_feed_cache_path ()
{
    local cache_key
    cache_key=$(echo "${FEED}" | sed 's/[^a-zA-Z0-9]/_/g')
    echo "$HOME/.cache/keroro-search/json/feed-${cache_key}.json"
}

function get_algorithm_cache_path ()
{
    echo "$HOME/.cache/keroro-search/json/feed-algorithm.json"
}

function refresh_notifications_cache ()
{
 echo -e "${Gray}Fetching YouTube notifications...${normal}"
 python3 "$NOTIFICATIONS_HELPER" --browser "$PREF_BROWSER" --limit 200 \
   --output "$HOME/.cache/keroro-search/json/feed-notifications.json"
}

function get_notifications_json ()
{
 local cache="$HOME/.cache/keroro-search/json/feed-notifications.json"
 if [[ "$notification_refresh_requested" == "yes" ]] || [[ ! -f "$cache" ]]; then
   notification_refresh_requested="no"
   if ! refresh_notifications_cache; then
     if [[ ! -f "$cache" ]]; then
       echo -e "${Red}Could not load notifications. Press any key to return.${normal}"
       read -N 1 -s
       return 1
     fi
     echo -e "${Yellow}Could not refresh notifications; showing the previous cache.${normal}"
   fi
 else
   echo -e "${Gray}Loading notifications from cache...${normal}"
 fi
 local slice_start=$((ITEM0 - 1))
 jq -s ".[${slice_start}:${slice_start}+${LIST_LENGTH}] | .[]" "$cache" \
   > "$HOME/.cache/keroro-search/json/video_search.json" || return 1
 printf '%s\n' "$db" "$ITEM" "$ITEM0" "$FEED" "$fzf_header" \
   > "$HOME/.cache/keroro-search/history/last_action.txt"
}

function browse_notifications ()
{
 local notification_refresh_requested="no"
 big_loop=1; ITEM="${1:-1}"; ITEM0="$ITEM"; FEED="NOTIFICATIONS_INBOX"
 while [ "$big_loop" -eq 1 ]; do
   fzf_header="${ICON_NOTIFICATIONS} YouTube Notifications | Videos $ITEM to $((ITEM + LIST_LENGTH - 1))"
   get_notifications_json || break
   get_data || break
   small_loop=1
   while [ "$small_loop" -eq 1 ]; do
     select_video
     case "$TITLE" in
       "Next Page"|"Previous Page"|"Refresh Notifications") small_loop=0 ;;
       "Abort Selection") small_loop=0; big_loop=0 ;;
       *) select_action ;;
     esac
   done
 done
 clear; clear_image
}

function get_feed_json ()
{
 if [[ "$FEED" == "NOTIFICATIONS_INBOX" ]]; then
   get_notifications_json
   return $?
 fi
 echo -e "${Gray}Downloading $FEED...${normal}";
 echo -e "$db\n$ITEM\n$ITEM0\n$FEED\n$fzf_header">$HOME/.cache/keroro-search/history/last_action.txt;

 local ytdlp_url
 if [[ "$FEED" == "TRENDING_PAGE" ]]; then
    ytdlp_url="youtube:trending"
 else
    ytdlp_url="https://www.youtube.com$FEED"
 fi

 # Only use caching for filtered searches
 if [[ -n "$YTDLP_MATCH_FILTER_ARG" ]] || [[ "$YTDLP_SORT_ARG" == "date" ]]; then
     local search_cache
     search_cache=$(get_search_cache_path)

     if [ ! -f "$search_cache" ]; then
         echo -e "${Gray}Fetching search results, building cache...${normal}";
         local -a ytdlp_args=(
           --cookies-from-browser "$PREF_BROWSER"
           --flat-playlist
           --extractor-args "youtubetab:approximate_date"
           --playlist-start 1
           --playlist-end 200
           -j "$ytdlp_url"
         )
         if [[ -n "$YTDLP_MATCH_FILTER_ARG" ]]; then
             ytdlp_args+=(--match-filter "$YTDLP_MATCH_FILTER_ARG")
         fi
         yt-dlp "${ytdlp_args[@]}" > "$search_cache"

         # Sort by timestamp if date sort requested
         if [[ "$YTDLP_SORT_ARG" == "date" ]]; then
             jq -s 'sort_by(.timestamp // 0) | reverse | .[]' \
                 "$search_cache" \
                 > "${search_cache}.tmp" 2>/dev/null \
                 && mv "${search_cache}.tmp" "$search_cache"
         fi
     else
         echo -e "${Gray}Loading from search cache...${normal}";
     fi

     # Slice the right page from cache
     slice_start=$(($ITEM0 - 1))
     jq -s ".[${slice_start}:${slice_start}+${LIST_LENGTH}] | .[]" \
         "$search_cache" \
         > "$HOME/.cache/keroro-search/json/video_search.json"
 else
     # Normal fetch without caching
     local fetch_end=$(($ITEM0 + $LIST_LENGTH - 1))
     local -a ytdlp_args=(
       --cookies-from-browser "$PREF_BROWSER"
       --flat-playlist
       --extractor-args "youtubetab:approximate_date"
       --playlist-start "$ITEM0"
       --playlist-end "$fetch_end"
       -j "$ytdlp_url"
     )
     yt-dlp "${ytdlp_args[@]}" > "$HOME/.cache/keroro-search/json/video_search.json"
 fi

 echo -e "${Gray}Completed $FEED.${normal}";
}

function get_playlist_videos_json ()
{
 echo -e "${Gray}Downloading $FEED...${normal}";
 echo -e "$db\n$ITEM\n$ITEM0\n$FEED\n$fzf_header">$HOME/.cache/keroro-search/history/last_action.txt;

 local ytdlp_url="https://www.youtube.com$FEED"

 # Build arguments array for safety instead of using eval
 local -a ytdlp_args
 ytdlp_args=(
    --ignore-config
    --flat-playlist
    --cookies-from-browser "$PREF_BROWSER"
    --extractor-args "youtubetab:approximate_date"
    --playlist-start "$ITEM0"
    --playlist-end "$(($ITEM0 + $(($LIST_LENGTH - 1))))"
    -j "$ytdlp_url"
 )
 if [[ -n "$YTDLP_MATCH_FILTER_ARG" ]]; then
     ytdlp_args+=(--match-filter "$YTDLP_MATCH_FILTER_ARG")
 fi

 yt-dlp "${ytdlp_args[@]}" > "$HOME/.cache/keroro-search/json/video_search.json"

 echo -e "${Gray}Completed $FEED.${normal}";
}

function get_data ()
{
 #fix json problem first seen Apr 12 2023, where each item in the json file takes two lines, not one. While and until this stands, this one-liner corrects the issue. Also LIST_LENGTH=$(($LIST_LENGTH * 2 )) in get_feed_json function, exactly because of this issue
 #if [ $db == "f" ]||[ $db == "t" ];then even=2;while [ $even -le $(cat $HOME/.cache/keroro-search/json/video_search.json|wc -l) ];do echo "$(head -$even $HOME/.cache/keroro-search/json/video_search.json|tail +$even)">>$HOME/.cache/keroro-search/json/video_search_temp.json;even=$(($even +2));done;mv $HOME/.cache/keroro-search/json/video_search_temp.json $HOME/.cache/keroro-search/json/video_search.json;fi;

 local filtered_results banned_json raw_count visible_count videos_only=false
 if [[ -z "$FEED" || ( "$FEED" == /results\?search_query=* && "$FEED" != *'&sp=EgIQAw%3D%3D' ) ]]; then
   videos_only=true
 fi
 filtered_results=$(mktemp /tmp/keroro-search-results-XXXXXX.json) || return 1
 banned_json=$(jq -cn --args '$ARGS.positional | map(select(length > 0) | ascii_downcase)' "${BANNED_KEYWORDS[@]}")
 raw_count=$(jq -s 'length' "$HOME/.cache/keroro-search/json/video_search.json")
 # Keep the cache as-is, so changing the ban list doesn't need a fresh download.
 if ! jq -s --argjson banned "$banned_json" --argjson start "$ITEM0" --argjson videos_only "$videos_only" '
   to_entries[]
   | .key as $row
   | .value
   | select(($videos_only | not) or (
       ._type != "playlist" and .ie_key != "YoutubeTab" and
       ([.url, .webpage_url] | any(.[]; (. // "") | test("/playlist([?#]|$)")) | not)
     ))
   | ((.title // "") | ascii_downcase) as $title
   | select(all($banned[]; . as $word | $title | contains($word) | not))
   | . + {keroro_original_position: ($start + $row)}
 ' "$HOME/.cache/keroro-search/json/video_search.json" > "$filtered_results"; then
   rm -f "$filtered_results"
   return 1
 fi
 visible_count=$(jq -s 'length' "$filtered_results")
 if (( raw_count > visible_count )); then
   echo -e "${Gray}Hidden $((raw_count - visible_count)) results.${normal}"
 fi
 jq -r '.keroro_original_position' "$filtered_results" > "$HOME/.cache/keroro-search/search/video/positions.txt"

 jq '.id' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/ids.txt;
 jq '.title' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/titles.txt;
 jq '.duration_string' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/lengths.txt;
 jq '.url // .webpage_url' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/urls.txt;
 jq '.timestamp' $filtered_results>$HOME/.cache/keroro-search/search/video/timestamps.txt;
 jq '.description' $filtered_results>$HOME/.cache/keroro-search/search/video/descriptions.txt;
 jq '.view_count' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/views.txt;
 jq '.channel_id // .uploader_id' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/channel_ids.txt;
 jq '.channel // .uploader' $filtered_results|sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g'>$HOME/.cache/keroro-search/search/video/channel_names.txt;
 jq '([.thumbnails[] | select(.height != null)] | (map(select(.height >= 360 and .height <= 480)) | sort_by(.height) | last.url) // last.url // .[0].url)' $filtered_results | sed 's/\\"/⁆/g;s/"//g;s/⁆/"/g' > $HOME/.cache/keroro-search/search/video/image_urls.txt;
 jq '.live_status' $filtered_results>$HOME/.cache/keroro-search/search/video/live_status.txt;
 if [[ $db == "c" ]];
 then jq '.playlist_uploader' $filtered_results|sed 's/"//g'>$HOME/.cache/keroro-search/search/video/channel_names.txt;
  jq '.playlist_uploader_id' $filtered_results|sed 's/"//g'>$HOME/.cache/keroro-search/search/video/channel_ids.txt;
  fi;
 local video_dir="$HOME/.cache/keroro-search/search/video"
 local -a thumbnail_queue=() ids image_urls timestamps live_status
 local i img_path img_url timestamp now diff days hours minutes d approximate_date weeks months years
 mapfile -t ids < "$video_dir/ids.txt"
 mapfile -t image_urls < "$video_dir/image_urls.txt"
 mapfile -t timestamps < "$video_dir/timestamps.txt"
 mapfile -t live_status < "$video_dir/live_status.txt"
 now=$(date +%s)
 for ((i=0; i<visible_count; i++)); do
  img_path="$HOME/.cache/keroro-search/jpg/img-${ids[i]}.jpg"
  if ! thumbnail_is_image "$img_path"; then
    img_url=${image_urls[i]}
    if [[ "$img_url" == "//"* ]]; then
      img_url="https:$img_url"
    fi
    if [[ -n "$img_url" ]] && [[ "$img_url" != "null" ]]; then
        thumbnail_queue+=("$img_path" "$img_url")
    fi
  fi;
  ### parse approx date
  timestamp=${timestamps[i]:-null}
  if [[ "$timestamp" != "null" ]];then
    diff=$((now - $timestamp))
    days=$((diff / 86400))
    hours=$(((diff % 86400) / 3600))
    minutes=$(((diff % 3600) / 60))
            d=$(date -d "@$timestamp" +%Y-%m-%d 2>/dev/null || date -r "$timestamp" +%Y-%m-%d 2>/dev/null)
    if [ $diff -lt 60 ]; then
      approximate_date="$minutes minute(s) ago"
    elif [ $diff -lt 3600 ]; then
      [ $minutes -eq 1 ] && approximate_date="$d (1 minute ago)" || approximate_date="$d ($minutes minutes ago)"
    elif [ $days -eq 0 ]; then
      [ $hours -eq 1 ] && approximate_date="$d (1 hour ago)" || approximate_date="$d ($hours hours ago)"
    elif [ $days -eq 1 ]; then approximate_date="$d (yesterday)"
    elif [ $days -lt 7 ]; then approximate_date="$d ($days days ago)"
    elif [ $days -lt 30 ]; then
      weeks=$((days / 7))
      [ $weeks -eq 1 ] && approximate_date="$d (1 week ago)" || approximate_date="$d ($weeks weeks ago)"
    elif [ $days -lt 365 ]; then
      months=$((days / 30))
      [ $months -eq 1 ] && approximate_date="1 month ago" || approximate_date="$months months ago"
    else
      years=$((days / 365))
      [ $years -eq 1 ] && approximate_date="1 year ago" || approximate_date="$years years ago"
    fi
  else
    approximate_date=${live_status[i]//_/ }
    approximate_date=${approximate_date//\"/}
  fi
  printf '%s\n' "$approximate_date"
 done > "$video_dir/shared.txt"
 echo -e "${Gray}Downloading thumbnails...${normal}";
 if (( ${#thumbnail_queue[@]} )); then
   download_video_thumbnails "${thumbnail_queue[@]}" &
 fi
 if [ $ITEM -gt 1 ];then echo -e "${Yellow}Previous Page${normal}">>$HOME/.cache/keroro-search/search/video/titles.txt;fi;
 if [ "$raw_count" -ge "$LIST_LENGTH" ]; then
   if [[ "$FEED" != "NOTIFICATIONS_INBOX" ]] || (( ITEM0 + LIST_LENGTH - 1 < $(jq -s 'length' "$HOME/.cache/keroro-search/json/feed-notifications.json") )); then
     echo -e "${Green}Next Page${normal}" >> "$HOME/.cache/keroro-search/search/video/titles.txt"
   fi
 fi
 if [[ "$FEED" == "NOTIFICATIONS_INBOX" ]]; then
   echo -e "${Cyan}Refresh Notifications${normal}" >> "$HOME/.cache/keroro-search/search/video/titles.txt"
 fi
 echo -e "${Red}Abort Selection${normal}">>$HOME/.cache/keroro-search/search/video/titles.txt;
 rm -f "$filtered_results"
}

function select_video ()
{
 PLAY="";
 PLAY=" $(cat -n $HOME/.cache/keroro-search/search/video/titles.txt|sed 's/^. *//g' |fzf\
 --info=hidden \
 --layout=reverse \
 --ansi \
 --height=100% \
 --prompt="$ICON_SELECT_VIDEO Select video: " \
 --header="$fzf_header" \
 --color=prompt:magenta \
 --preview-window=left,40% \
 --tabstop=1 \
 --no-margin  \
 --bind=right:accept \
 --expect=shift-left,shift-right \
 +m \
 -i \
 --exact --cycle \
 --preview='
 hght=$(($FZF_PREVIEW_COLUMNS /3));\
 if [[ "$IMAGE_SUPPORT" == "kitty" ]];then clear_image;fi;\
 i=$(echo {}|cut -b -2);echo $i>$HOME/.cache/keroro-search/search/video/index.txt;\
 if [[ "$IMAGE_SUPPORT" == "ueberz"* ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
 if [[ "$IMAGE_SUPPORT" == "kitty" ]]&&[[ $kitty_version -le 21 ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
 TITLE_WITH_COLOR="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/titles.txt)";\
 TITLE=$(echo "$TITLE_WITH_COLOR" | sed "s/\x1b\[[0-9;]*m//g");\
 channel_name="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/channel_names.txt)";\
 channel_jpg="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/channel_ids.txt)"".jpg";\
 if [[ "$TITLE" == "Previous Page" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/previous.png;\
 elif [[ "$TITLE" == "Next Page" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/next.png;\
 elif [[ "$TITLE" == "Abort Selection" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/abort.png;\
 elif [[ "$TITLE" == "Refresh Notifications" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/notification.png;\
 else \
  img_path="$HOME/.cache/keroro-search/jpg/img-""$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/ids.txt)"".jpg";\
  if wait_for_thumbnail "$img_path"; then \
    draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$img_path"; \
  else \
    printf "\n\n      Thumbnail unavailable\n"; \
  fi; \
 fi;\
 ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
 echo -e "\n\e[33m$TITLE_WITH_COLOR\e[m" |fold -w $FZF_PREVIEW_COLUMNS -s ; \
 ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
 if [[ $TITLE != "Abort Selection" ]]&&[[ $TITLE != "Previous Page" ]]&&[[ $TITLE != "Next Page" ]]&&[[ $TITLE != "Refresh Notifications" ]];\
 then  LENGTH="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/lengths.txt)";\
  SHARED="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/shared.txt)";\
  if [[ $SHARED == "is upcoming" ]];then echo -e "\n\e[32mShared: \e[31m$SHARED\e[m";else echo -e "\n\e[32mShared: \e[36m$SHARED\e[m";fi;\
  if [[ $LENGTH != "null" ]];then echo -e "\e[32mLength: \e[36m$LENGTH\e[m";fi;\
  VIEWS="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/views.txt)";\
  if [[ $VIEWS != "null" ]];then printf "\e[32mViews :\e[36m %'\''d\n" $VIEWS;fi;\
  if [[ $db != "c" ]] && [[ "$channel_name" != "null" ]] && [[ -n "$channel_name" ]];\
  then ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
   echo -e "\n\e[32mChannel: \e[33m$channel_name\e[m" |fold -w $FZF_PREVIEW_COLUMNS -s;\
  fi;\
  DESCRIPTION="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/descriptions.txt)";\
  if [[ $DESCRIPTION != "null" ]];
  then ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
   echo -e "\n\x1b[38;5;250m$DESCRIPTION\e[m"|fold -w $FZF_PREVIEW_COLUMNS -s; \
  fi;
 fi;')";
 clear_image;
 i=$(cat $HOME/.cache/keroro-search/search/video/index.txt);
  notification_img="$HOME/.cache/keroro-search/jpg/img-"$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/ids.txt)".jpg";
 play_now="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/urls.txt)";
 TITLE=$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/titles.txt);
 TITLE=$(echo "$TITLE" | sed 's/\x1b\[[0-9;]*m//g');
 if [[ "$TITLE" == "Refresh Notifications" ]] && [[ "$PLAY" != " " ]] && [[ "$PLAY" != *"shift-left"* ]] && [[ "$PLAY" != *"shift-right"* ]]; then
   notification_refresh_requested="yes"
   ITEM=1; ITEM0=1; small_loop=0
   PLAY=""
   return
 fi
 channel_name="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/channel_names.txt)";
 channel_id="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/video/channel_ids.txt)";
 if [ $ITEM  -ge $LIST_LENGTH ]&&[[ $PLAY == *"shift-left"* ]]; then TITLE="Previous Page";fi;
 if [ $ITEM  -le $LIST_LENGTH ]&&[[ $PLAY == *"shift-left"* ]]; then TITLE="Abort Selection";fi;
 if [[ $PLAY == *"shift-right"* ]]; then TITLE="Next Page";fi;
 if [[ $TITLE == "Next Page" ]];
 then ITEM=$(($ITEM + $LIST_LENGTH));
  #change implemented when the 2-lines-per-item-in-the-json-file issue appeared
  #if [[ $db == "f" ]]||[[ $db == "t" ]]; then ITEM0=$(($ITEM0 + $LIST_LENGTH * 2));else ITEM0=$ITEM;fi;
  ITEM0=$ITEM;
 fi;
 if [[ $TITLE == "Previous Page" ]];
 then ITEM=$(($ITEM - $LIST_LENGTH));
  #change implemented when the 2-lines-per-item-in-the-json-file issue appeared
  #if [[ $db == "f" ]]||[[ $db == "t" ]]; then ITEM0=$(($ITEM0 - $LIST_LENGTH * 2));else ITEM0=$ITEM;fi;
  ITEM0=$ITEM;
 fi;
 if [[ $TITLE == "Abort Selection" ]];then big_loop=0;fi;
 if [[ $PLAY == " " ]]; then echo "ABORT!"; TITLE="Abort Selection";big_loop=0;clear;fi;
 PLAY="";
}

function enter_download_directory ()
{
 # Use an existing absolute path as is; otherwise treat it as relative to $HOME.
 local dir="$DOWNLOAD_DIRECTORY"
 if [[ "$dir" != /* ]] || [[ ! -d "$dir" ]]; then dir="$HOME/${dir#/}"; fi
 if ! cd -- "$dir"; then
   echo -e "${Red}Cannot open download directory: ${dir}${normal}"
   sleep "$TERMINAL_MESSAGE_DURATION"
   return 1
 fi
 echo -e "${Gray}Directory: ${dir}"
}

function download_video ()
{
 enter_download_directory || return 1;
 echo -e "${Gray}Downloading $play_now${normal}...]";
 notify $NOTIFICATION_DURATION "$SHARE_DIR"/download.png "Video Downloading: $TITLE";
 if ! yt-dlp "$play_now"; then
  echo -e "${Red}Video download failed.${normal}";
  sleep $TERMINAL_MESSAGE_DURATION;
  cd ;
  return 1;
 fi;
 notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Video Downloading of $TITLE is now complete.";
 echo -e "${Green}Video Downloading of${Yellow}${bold} $TITLE ${Green}is now complete.${normal}";
 sleep $TERMINAL_MESSAGE_DURATION;
 cd ;
 clear;
}

function download_audio ()
{
 enter_download_directory || return 1;
 echo -e "${Gray}Downloading audio  of $play_now...${normal}";
 notify $NOTIFICATION_DURATION "$SHARE_DIR"/download.png "Audio Downloading: $TITLE";
 if ! yt-dlp --extract-audio --audio-quality 0 --embed-thumbnail "$play_now"; then
  echo -e "${Red}Audio download failed.${normal}";
  sleep $TERMINAL_MESSAGE_DURATION;
  cd ;
  return 1;
 fi;
 notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Audio Downloading of $TITLE is now complete.";
 echo -e "${Green}Audio Downloading of${Yellow}${bold} $TITLE ${Green}is now complete.${normal}";
 sleep $TERMINAL_MESSAGE_DURATION;
 cd ;
 clear;
}

function print_comment()
{
  echo -e "$1 ${Yellow}${COMMENT_AUTHORS[$2]//\"/} ${Gray}wrote ${COMMENT_TIME_TEXT[$2]//@#@#/ }: ${COMMENT_LIKE_COUNT[$2]//@#@#/ }"|sed 's/🖒 0//'
  
  # Safer quote cleanup
  COMMENT_TEXT[$2]="${COMMENT_TEXT[$2]#\"}"   # remove leading "  (safer than /\"/ )
  COMMENT_TEXT[$2]="${COMMENT_TEXT[$2]%\"}"   # remove trailing " (handles empty strings)
  COMMENT_TEXT[$2]="${COMMENT_TEXT[$2]//\\\"/\"}" # substitute all \" with "
  
  echo -e "${Gray}> $3${COMMENT_TEXT[$2]//@#@#/ }"|fold -s -w $cols
}

function get_comment_arrays()
{
 unset COMMENT_AUTHORS
 unset COMMENT_TIME_TEXT
 unset COMMENT_LIKE_COUNT
 unset COMMENT_TEXT
 COMMENT_AUTHORS=($(echo $(jq ".comments[].author" $HOME/.cache/keroro-search/comments/comments.info.json)))
 COMMENT_TIME_TEXT=($(echo $(jq -r ".comments[]._time_text" $HOME/.cache/keroro-search/comments/comments.info.json|sed 's/ /@#@#/g')))
 COMMENT_LIKE_COUNT=($(echo $(jq ".comments[].like_count" $HOME/.cache/keroro-search/comments/comments.info.json|sed 's/^/🖒@#@#/g')))
 COMMENT_TEXT=($(echo $(jq  ".comments[].text" $HOME/.cache/keroro-search/comments/comments.info.json|sed 's/ /@#@#/g')))
}

function get_pinned_index()
{
 pindex="$(jq '.comments[].is_pinned' ~/.cache/keroro-search/comments/comments.info.json|grep -n "true")"
 if [[ -n "$pindex" ]]
 then
  pindex="${pindex/:*/}"
  ((pindex--))
 fi
}

function print_pinned_comment()
{

 if [[ -n "$pindex" ]]
 then
  draw_line "${Gray}" 
  print_comment "${Red}🖈" "$pindex" "${Gray}"
  draw_line "${Gray}"
 fi
}

function load_comments()
{
 if [[ $COMMENTS_TOGGLE == "yes" ]]
 then
  cols=$(tput cols)
  echo -e "${Gray}""Loading description & comments... Please wait."
  local info_json="$HOME/.cache/keroro-search/comments/comments.info.json"
  rm -f "$info_json"

  local comments_sort_arg="$COMMENTS_SORT"
  [[ $COMMENTS_SORT == "old" ]] && comments_sort_arg="new"
  local max_comments_arg="$COMMENTS_MAX"
  [[ $COMMENTS_SORT == "old" ]] && max_comments_arg="all"

  local try=0
  while [ $try -lt 2 ] && [ ! -f "$info_json" ]; do
   [ $try -gt 0 ] && sleep 1.5
   yt-dlp -q --write-comments --no-download --extractor-args "youtube:max_comments=$max_comments_arg,all,$COMMENT_REPLIES_MAX;comment_sort=$comments_sort_arg" --write-info-json "$play_now" -o $HOME/.cache/keroro-search/comments/comments>/dev/null 2>&1;
   ((try++))
  done

  if [[ $COMMENTS_SORT != "old" ]]
  then
   get_comment_arrays
   com_line=0
   com_count="$(jq '.comment_count' $HOME/.cache/keroro-search/comments/comments.info.json)"
   get_pinned_index
   draw_line "${Gray}";  draw_line "${Gray}"
   echo -e "\n${Yellow}${bold}DESCRIPTION${normal}\n\n${Green}$(jq '.description' $HOME/.cache/keroro-search/comments/comments.info.json)"
   draw_line "${Gray}";  draw_line "${Gray}"
   echo -e "\n${Yellow}${bold}COMMENTS${normal}${Gray} ($com_count)"
   if [[ $com_count -eq 0 ]];then echo -e "No comments";else echo -e "View $COMMENTS_SORT comments first:\n";fi
   if [[ $PINNED_COMMENTS == "first" ]]
   then
    print_pinned_comment;
   fi
   while [ $com_line -le $((com_count-1)) ]
   do
    if [[ $com_line != $pindex ]]
    then
      print_comment "${Gray}$((com_line+1)) " "$com_line" "${Cyan}"
     ((com_line++))
     draw_line "${Gray}"
    else
     ((com_line++))
    fi
   done
   if [[ $PINNED_COMMENTS == "last" ]]
   then
    print_pinned_comment
   fi
  else
   com_count="$(jq '.comment_count' $HOME/.cache/keroro-search/comments/comments.info.json)"
   get_comment_arrays
   draw_line "${Gray}";  draw_line "${Gray}"
   echo -e "\n${Yellow}${bold}DESCRIPTION${normal}\n\n${Green}$(jq '.description' $HOME/.cache/keroro-search/comments/comments.info.json)"|fold -s -w $cols
   draw_line "${Gray}";  draw_line "${Gray}"
   if [[ $com_count -gt $COMMENTS_MAX ]];then com_last=$((com_count-COMMENTS_MAX));else com_last=0;fi
      echo -e "\n${Yellow}${bold}COMMENTS${normal}${Gray} ($((com_count-com-last)))"
   if [[ $com_count -eq 0 ]];then echo -e "No comments";else echo -e "View $COMMENTS_SORT comments first:\n";fi
   get_pinned_index
   if [[ $PINNED_COMMENTS == "first" ]]
   then
    print_pinned_comment;
   fi
   com_line=$((com_count-1))
   c_i=0
   while [ $com_line -ge $com_last ]
   do
    if [[ $com_line != $pindex ]]
    then
     print_comment "${Gray}$((c_i+1))" "$com_line" "${Cyan}"
     ((com_line--))
     ((c_i++))
     draw_line "${Gray}"
    else
     ((com_line--))
    fi
   done
   if [[ $PINNED_COMMENTS == "last" ]]
   then
    print_pinned_comment
   fi

###################
  fi
 fi
 print_mpv_video_shortcuts
}

function message_audio_video ()
{
 echo -e "${Gray}Playing: $play_now\nTitle  : $TITLE\nChannel: $channel_name${normal}";
 if [[ -n "$play_now" ]] && [[ -n "$TITLE" ]] && [[ -z "$(tail -1 $HOME/.cache/keroro-search/history/watch_history.txt|grep -F -- " $play_now " )" ]];
 then echo "$channel_id"" ""$channel_name"" ""$play_now"" ""$TITLE">>$HOME/.cache/keroro-search/history/watch_history.txt;
 fi;
 notify $NOTIFICATION_DURATION "$notification_img" "Playing: $TITLE";
 }

function play_audio ()
{
 message_audio_video
 load_comments
 play_media "ba" "$@" \
  --force-window=no --terminal=yes --input-terminal=yes \
  --msg-level=all=warn,statusline=status \
  --term-status-msg='${time-pos} / ${duration}' --term-osd-bar
 play_now=""
 TITLE=""
}

function play_with_newpipe ()
(
 local quality="$1"
 local streams
 local -a urls mpv_args

 if ! command -v keroro-newpipe >/dev/null 2>&1; then
   echo "NewPipeExtractor helper is missing. See the Keroro Search README." >&2
   return 1
 fi

 local log status attempt announced=no
 log=$(mktemp) || return 1
 trap 'rm -f -- "$log"' EXIT
 for attempt in 1 2; do
   if streams=$(timeout 45s keroro-newpipe "$play_now" "$quality" 2>"$log"); then
     mapfile -t urls <<< "$streams"
     if (( ${#urls[@]} > 2 )) || [[ ${urls[0]} != https://* ]] ||
        { (( ${#urls[@]} == 2 )) && [[ ${urls[1]} != https://* ]]; }; then
       echo "NewPipeExtractor returned invalid stream URLs." >&2
       return 1
     fi

     mpv_args=(--no-ytdl --script-opts-append='ytdl_hook-exclude=.*' "--force-media-title=$TITLE")
     if [[ "$quality" == audio ]]; then
       mpv_args+=(--no-video --force-window=no --terminal=yes --input-terminal=yes
         --term-status-msg='${time-pos} / ${duration}' --term-osd-bar)
     elif (( ${#urls[@]} == 2 )); then
       mpv_args+=("--audio-file=${urls[1]}")
     fi

     if [[ "$announced" == no ]]; then
       message_audio_video
       announced=yes
     fi
     : > "$log"
     mpv "${mpv_args[@]}" --log-file="$log" -- "${urls[0]}" && return 0
     status=$?
     # Only retry when mpv could not open the stream.
     (( status == 2 )) || return "$status"
     echo "mpv could not open the NewPipe stream." >&2
   else
     status=$?
     cat "$log" >&2
     if (( status == 124 )); then
       echo "NewPipe extraction timed out after 45 seconds." >&2
     elif (( status != 1 )) || ! grep -Eiq 'timeout|timed out|connection|reset by peer|unexpected end|temporar|network|unable to resolve|\b5[0-9]{2}\b' "$log"; then
       return "$status"
     fi
   fi
   if (( attempt == 2 )) || grep -Eiq '\b(429|403)\b|too many requests|rate[ _-]?limit|captcha|sign in|forbidden' "$log"; then
     return "$status"
   fi
   echo "Retrying NewPipe once in 2 seconds..." >&2
   sleep 2 || return 1
 done
)

function select_newpipe_quality ()
{
 local options="$1"
 local selection quality
 while selection=$(printf '%b\n' "$options" | run_fzf "Select NewPipeExtractor quality " --no-print-query); do
   case "$selection" in
     *"Play Best Video") quality=1080 ;;
     *"Play Best Audio") quality=audio ;;
     *"Play Video 720p") quality=720 ;;
     *"Play Video 480p") quality=480 ;;
     *"Play Video 360p") quality=360 ;;
     *"Play Video 144p") quality=144 ;;
     *) return 1 ;;
   esac
   if play_with_newpipe "$quality"; then
     return 0
   fi
   printf 'NewPipeExtractor playback failed. Press Enter to return.\n' >&2
   read -r || return 1
 done
 return 1
}

function select_action ()
{
 clear;
 # Build the action menu
 local playback_options="${Green}${ICON_PLAY}${normal} Play Best Video\n${Green}${ICON_PLAY_AUDIO}${normal} Play Best Audio\n${Green}${ICON_PLAY}${normal} Play Video 720p\n${Green}${ICON_PLAY}${normal} Play Video 480p\n${Green}${ICON_PLAY}${normal} Play Video 360p\n${Green}${ICON_PLAY}${normal} Play Video 144p"
 local menu_options="$playback_options\n${Cyan}${ICON_DOWNLOAD}${normal} Download Video\n${Cyan}${ICON_DOWNLOAD}${normal} Download Audio\n${Red}${ICON_LIKE}${normal} Like Video"
 
 if command -v keroro-newpipe >/dev/null 2>&1; then
   menu_options+="\n${Green}${ICON_PLAY}${normal} Play with NewPipeExtractor"
 fi

 # Add channel options only when we actually have enough info to act on them
 if [[ -n "$channel_id" && "$channel_id" != "null" ]] && [[ -n "$channel_name" && "$channel_name" != "null" ]]; then
    menu_options+="\n${Yellow}${ICON_CHANNEL}${normal} Browse Feed of channel \"$channel_name\""
 fi
 if [[ "$channel_name" != "null" ]] && [[ -n "$channel_name" ]] && { [[ "$FEED" != "NOTIFICATIONS_INBOX" ]] || { [[ -n "$channel_id" ]] && [[ "$channel_id" != "null" ]]; }; }; then
    menu_options+="\n${Yellow}${ICON_SUBSCRIBE}${normal} Subscribe to channel \"$channel_name\""
 fi

# Conditionally add the Refresh option if browsing a playlist
 if [[ "$FEED" == *"/playlist?list="* ]]; then
    menu_options+="\n${Cyan}${ICON_REPEAT}${normal} Refresh Playlist Cache"
    menu_options+="\n${Green}${ICON_SAVE}${normal} Save Playlist to 'Your Playlists'"
    menu_options+="\n${Green}${ICON_PLAY}${normal} Play Playlist (from here)"
    menu_options+="\n${Green}${ICON_PLAY_AUDIO}${normal} Play Playlist Audio (from here)"
 fi

# Add refresh option if browsing a cached search
 if [[ -n "$YTDLP_MATCH_FILTER_ARG" ]] || [[ "$YTDLP_SORT_ARG" == "date" ]]; then
    menu_options+="\n${Cyan}${ICON_REPEAT}${normal} Refresh Search Cache"
 fi

 # Add refresh option if browsing subscription or algorithm feed
 if [[ "$FEED" == "/feed/subscriptions" ]]; then
    menu_options+="\n${Cyan}${ICON_REPEAT}${normal} Refresh Subscription Feed Cache"
 fi
 if [[ "$FEED" == "" ]]; then
    menu_options+="\n${Cyan}${ICON_REPEAT}${normal} Refresh Algorithm Feed Cache"
 fi
 if [[ "$FEED" == "NOTIFICATIONS_INBOX" ]]; then
    menu_options+="\n${Cyan}${ICON_REPEAT}${normal} Refresh Notifications"
 fi

 menu_options+="\n${Magenta}${ICON_BROWSER}${normal} Open in browser\n${Magenta}${ICON_LINK}${normal} Copy link\n${Magenta}${ICON_LINK}${normal} Send to FreeTube\n${Cyan}${ICON_BACK}${normal} Back\n${Cyan}${ICON_MAIN_MENU}${normal} Back to Main Menu"

 while true; do
   ACTION="$(echo -e "$menu_options"|run_fzf "Select action ")" || ACTION=""
   [[ "$ACTION" == *"Play with NewPipeExtractor"* ]] || break
   if select_newpipe_quality "$playback_options"; then
     play_now=""; TITLE=""; ACTION=""
     return 0
   fi
   clear
 done
 case $ACTION in
   *"Play Best Video"*) message_audio_video;load_comments&LOAD_COMMENTS_PID=$!;
   play_media "$(get_video_format 1080)" "$play_now"
   kill "$LOAD_COMMENTS_PID" 2>/dev/null;play_now="";TITLE="";
  ;;
  *"Play Best Audio"*) play_audio "$play_now"
  ;;
  *"Play Video 720p"*) message_audio_video;load_comments&LOAD_COMMENTS_PID=$!;
   play_media "$(get_video_format 720)" "$play_now"
   kill "$LOAD_COMMENTS_PID" 2>/dev/null;play_now="";TITLE="";
  ;;
  *"Play Video 480p"*) message_audio_video;load_comments&LOAD_COMMENTS_PID=$!;
   play_media "$(get_video_format 480)" "$play_now"
   kill "$LOAD_COMMENTS_PID" 2>/dev/null;play_now="";TITLE="";
  ;;
  *"Play Video 360p"*) message_audio_video;load_comments&LOAD_COMMENTS_PID=$!;
   play_media "$(get_video_format 360)" "$play_now"
   kill "$LOAD_COMMENTS_PID" 2>/dev/null;play_now="";TITLE="";
  ;;
  *"Play Video 144p"*) message_audio_video;load_comments&LOAD_COMMENTS_PID=$!;
   play_media "$(get_video_format 144)" "$play_now"
   kill "$LOAD_COMMENTS_PID" 2>/dev/null;play_now="";TITLE="";
  ;;
  *"Download Video"*) clear;download_video && echo -e "\n${Green}Video Download complete.\n${normal}";
  ;;
  *"Download Audio"*) clear;download_audio && echo -e "\n${Green}Audio Download complete.${normal}\n";
  ;;
  *"Like Video"*) clear;
   if ! video_is_liked "$play_now"; then
   echo "$channel_id"" ""$channel_name"" ""$play_now"" ""$TITLE">>$HOME/.cache/keroro-search/history/liked.txt;
   notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "❤️ Video added to Liked Videos.";
   else notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "❤️ Video already added to Liked Videos.";
   fi;
  ;;
  *"Refresh Playlist Cache"*)
      local playlist_id=$(echo "$FEED" | sed 's/\/playlist?list=//')
      # Use a wildcard to find all page caches for this playlist
      local cache_files_pattern="$HOME/.cache/keroro-search/json/playlist-${playlist_id}-p*.json"
      # Check if any files match the pattern before trying to delete
      if ls $cache_files_pattern 1> /dev/null 2>&1; then
        rm $cache_files_pattern
        notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Cache cleared. Re-open playlist to refresh."
      else
        notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No cache found for this playlist."
      fi
      ;;
  *"Refresh Search Cache"*)
      local search_cache
      search_cache=$(get_search_cache_path)
      if [ -f "$search_cache" ]; then
          rm "$search_cache"
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Search cache cleared. Re-search to refresh."
      else
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No search cache found."
      fi
      ;;
  *"Refresh Subscription Feed Cache"*) 
      feed_cache=$(get_feed_cache_path)
      if [ -f "$feed_cache" ]; then
          rm "$feed_cache"
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Subscription feed cache cleared. Re-open feed to refresh."
      else
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No subscription feed cache found."
      fi
      ;;
  *"Refresh Notifications"*)
      notification_refresh_requested="yes"
      ITEM=1; ITEM0=1; small_loop=0
      ;;
  *"Refresh Algorithm Feed Cache"*)
      algorithm_cache=$(get_algorithm_cache_path)
      if [ -f "$algorithm_cache" ]; then
          rm "$algorithm_cache"
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Algorithm feed cache cleared. Re-open feed to refresh."
      else
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "No algorithm feed cache found."
      fi
      ;;
  *"Play Playlist (from here)"*)
      local playlist_id=$(echo "$FEED" | sed 's/.*list=//;s/&.*//')
      local original_position
      original_position=$(sed -n "${i}p" "$HOME/.cache/keroro-search/search/video/positions.txt")
      local start_idx=$((original_position - 1))
      message_audio_video;load_comments&LOAD_COMMENTS_PID=$!;
      play_media "" "https://www.youtube.com/playlist?list=$playlist_id" "--playlist-start=$start_idx"
      kill "$LOAD_COMMENTS_PID" 2>/dev/null;play_now="";TITLE="";
  ;;
  *"Play Playlist Audio (from here)"*)
      local playlist_id=$(echo "$FEED" | sed 's/.*list=//;s/&.*//')
      local original_position
      original_position=$(sed -n "${i}p" "$HOME/.cache/keroro-search/search/video/positions.txt")
      local start_idx=$((original_position - 1))
      play_audio "https://www.youtube.com/playlist?list=$playlist_id" "--playlist-start=$start_idx"
  ;;
  *"Save Playlist to 'Your Playlists'"*)
      local playlist_id=$(echo "$FEED" | sed 's/.*list=//;s/&.*//')
      if [[ -n "$playlist_id" ]] && [[ -n "$selected_playlist_title" ]]; then
          local already_saved=0
          # check if we already have this one
          if grep -q "^${playlist_id}	" "$HOME/.cache/keroro-search/playlists/saved_playlists.txt"; then
               already_saved=1
          fi

          if [[ $already_saved -eq 0 ]]; then
               echo -e "$playlist_id\t$selected_playlist_title" >> "$HOME/.cache/keroro-search/playlists/saved_playlists.txt"
          fi

          # try to grab the thumb
          local thumb_src="$selected_playlist_thumb_path"
          if [[ ! -f "$thumb_src" ]]; then
              # look in the usual spot if it's missing
              thumb_src="$HOME/.cache/keroro-search/jpg/img-${playlist_id}.jpg"
          fi

          if [[ -f "$thumb_src" ]]; then
               cp "$thumb_src" "$HOME/.cache/keroro-search/jpg/playlist-${playlist_id}.jpg"
          fi

          if [[ $already_saved -eq 1 ]]; then
               notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Playlist already saved (thumbnail updated)."
          else
               notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Playlist saved to 'Your Playlists'."
          fi
      else
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Could not save playlist (missing ID or Title)."
      fi
      ;;
  *"Browse Feed of channel"*) clear;db="c"; P="$channel_id";
   channel_feed;
  ;;
  *"Subscribe to channel"*) clear;
    if [[ -n "$channel_id" && "$channel_id" != "null" ]] && [[ -n "$(grep -F "$channel_id" "$HOME/.cache/keroro-search/subscriptions/subscriptions.txt")" ]];
    then notify $NOTIFICATION_DURATION "$HOME/.cache/keroro-search/subscriptions/jpg/$channel_id.jpg" "You are already subscribed to $channel_name ";
    elif [[ -z "$channel_name" || "$channel_name" == "null" ]]; then
      notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "❌ You cannot subscribe to this channel (null)";
    else
      C=${channel_name// /+};C=${C//\'/%27};
      echo -e "${Gray}Downloading data of $channel_name${normal}${Green} channel...${normal}";
      chan_fetch_url="$(get_channel_browser_url "$channel_id")"
      if [[ "$chan_fetch_url" == "https://www.youtube.com" ]]; then
          chan_fetch_url="https://www.youtube.com/results?search_query=$C&sp=EgIQAg%253D%253D"
      fi
      yt-dlp --cookies-from-browser "$PREF_BROWSER" --flat-playlist --playlist-start 1 --playlist-end 10 -j "$chan_fetch_url" > "$HOME/.cache/keroro-search/json/channel_search.json" 2>/dev/null;

      # flat-playlist feeds sometimes give us a null channel_id, so try resolving the real one by name
      if [[ -z "$channel_id" || "$channel_id" == "null" ]]; then
          local resolved_entry
          resolved_entry="$(jq -s -c --arg name "$channel_name" '
            map(select(((.title // .channel // "") | ascii_downcase) == ($name | ascii_downcase))) | first // empty
          ' "$HOME/.cache/keroro-search/json/channel_search.json")"
          if [[ -n "$resolved_entry" ]]; then
              channel_id="$(printf '%s\n' "$resolved_entry" | jq -r '.channel_id // .id // .uploader_id // empty')"
              channel_thumbnail_url="$(printf '%s\n' "$resolved_entry" | jq -r '.thumbnails[1].url // .thumbnails[0].url // empty')"
          else
              channel_thumbnail_url=""
          fi
      else
          channel_thumbnail_url="$(jq -r '.thumbnails[1].url // .thumbnails[0].url // empty' "$HOME/.cache/keroro-search/json/channel_search.json" | head -n 1)";
      fi

      if [[ -z "$channel_id" || "$channel_id" == "null" ]]; then
          notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "❌ Could not find channel ID for $channel_name";
      elif [[ -n "$(grep -F "$channel_id" "$HOME/.cache/keroro-search/subscriptions/subscriptions.txt")" ]]; then
          notify $NOTIFICATION_DURATION "$HOME/.cache/keroro-search/subscriptions/jpg/$channel_id.jpg" "You are already subscribed to $channel_name ";
      else
          echo -e "${Gray}Downloading thumbnail of $channel_name channel...${normal}";
          if [[ -n "$channel_thumbnail_url" ]]; then
              if [[ "$channel_thumbnail_url" == "//"* ]]; then channel_thumbnail_url="https:$channel_thumbnail_url"; fi
              curl -s -o "$HOME/.cache/keroro-search/subscriptions/jpg/$channel_id.jpg" "$channel_thumbnail_url" 2>/dev/null;
          fi
          echo -e "${Gray}Done.${normal}";
          echo "$channel_id $channel_name" >> "$HOME/.cache/keroro-search/subscriptions/subscriptions.txt";
          notify $NOTIFICATION_DURATION "$HOME/.cache/keroro-search/subscriptions/jpg/$channel_id.jpg" "You have subscribed to $channel_name ";
          echo -e "${Red}${bold}NOTICE: ${Yellow}${bold}In order for this action to take effect in YouTube, you need to subscribe manually from a browser as well.\nDo you want to do it now? (Y/y)${normal}"|fold -w 75 -s;
          read -N 1 sas;echo -e "\n";
          if [[ $sas == Y ]] || [[ $sas == y ]];then
              target_chan_url="$(get_channel_browser_url "$channel_id")"
              $LINK_BROWSER "$target_chan_url" &
              echo -e "${Gray}Opened $PREF_BROWSER${normal}"
          fi;
      fi;
    fi;
  ;;
  *"Open in browser"*)clear;notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "🌐 Opening video in browser..."& $LINK_BROWSER "$play_now";
  ;;
  *"Send to FreeTube"*) clear; freetube "$play_now" >/dev/null 2>&1 & disown; notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "📺 Sent to FreeTube.";
  ;;
  *"Copy link"*) clear; copy_to_clipboard "$play_now" && notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "🔗 Link copied to clipboard.";
  ;;
  *"Back to Main Menu"*) clear; exec "$0"; # Restart the script
  ;;
  *"Back"*) clear; # No action needed, just return to select_video
  ;;
   "") clear; # User pressed ESC, go back to video list
   ;;
  *)echo -e "\n😕${Yellow}${bold}$ACTION${normal} ${Green}is an invalid key, please try again.\n"; sleep $TERMINAL_MESSAGE_DURATION;clear;
  ;;
 esac
 ACTION="";
 sleep .5
}

function browse_selected_playlist ()
{
 [[ -n "$selected_playlist_id" ]] || return 0
 local generic_cache_file video_cache_file
 generic_cache_file="$HOME/.cache/keroro-search/json/video_search.json"
 big_loop=1;
 ITEM=1;
 ITEM0=1;
 FEED="/playlist?list=$selected_playlist_id";

 while [ $big_loop -eq 1 ]; do
    fzf_header="$ICON_PLAYLIST Playlist: $selected_playlist_title | Videos $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";

    # Use a unique cache file for each page
    video_cache_file="$HOME/.cache/keroro-search/json/playlist-${selected_playlist_id}-p${ITEM}.json"

    if [ -f "$video_cache_file" ] && [ ! -s "$video_cache_file" ]; then
        rm "$video_cache_file"
    fi

    if [ -f "$video_cache_file" ]; then
        echo -e "${Gray}Loading playlist page from cache...${normal}";
        cp "$video_cache_file" "$generic_cache_file"
    else
        echo -e "${Gray}Fetching playlist page, creating cache...${normal}";
        get_playlist_videos_json;
        if [ -s "$generic_cache_file" ]; then
            cp "$generic_cache_file" "$video_cache_file"
        fi
    fi

    get_data;

    small_loop=1;
    while [ $small_loop -eq 1 ];
    do select_video ;
     if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
     if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
     if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
    done;
 done;
}

function select_album ()
{
 local query="$1" limit="${ALBUM_SEARCH_LIMIT:-10}"
 local rows quick_rows search_rows updated selection album_id artist_id artist_name artists prompt
 local mode=search target="$query"
 local -a options refresh_options
 [[ "$limit" =~ ^[1-9][0-9]*$ ]] || limit=10
 options=(--limit "$limit")

 echo "Loading YouTube Music albums..."
 if ! rows=$(python3 "$ALBUMS_HELPER" "$mode" "${options[@]}" -- "$target"); then
   sleep "$TERMINAL_MESSAGE_DURATION"
   return 1
 fi

 while true; do
   if [[ "$mode" == artists ]]; then
     if ! selection=$(run_fzf "$ICON_CHANNEL Select an artist " --delimiter=$'\t' --with-nth=2.. <<< "$artists"); then
       mode=search
       target=$query
       artist_name=""
       rows=$search_rows
       continue
     fi
     selection=${selection##*$'\n'}
     IFS=$'\t' read -r artist_id artist_name <<< "$selection"
     echo "Loading albums by $artist_name..."
     if updated=$(python3 "$ALBUMS_HELPER" discography --all -- "$artist_id"); then
       mode=discography
       target=$artist_id
       rows=$updated
     else
       sleep "$TERMINAL_MESSAGE_DURATION"
     fi
     continue
   fi

   prompt="${artist_name:-YouTube Music} albums"
   if [[ -z "$rows" ]]; then prompt="$prompt (no results)"; fi
   selection=$(
     {
       if [[ -n "$rows" ]]; then printf '%s\n' "$rows"; fi
       if [[ "$mode" == search ]]; then
         if [[ "${options[0]}" != --all ]]; then
           printf 'all\t\tShow all matching albums\n'
         fi
         printf 'artist\t\tBrowse artist discography\n'
       else
         printf 'back\t\tBack to artist selection\n'
       fi
       printf 'refresh\t\tRefresh results\n'
     } | run_fzf "$ICON_PLAYLIST $prompt " --delimiter=$'\t' --with-nth=3..
   ) || {
     if [[ "$mode" == discography ]]; then
       mode=artists
       continue
     fi
     if [[ "${options[0]}" == --all ]]; then
       options=(--limit "$limit")
       rows=$quick_rows
       continue
     fi
     return 1
   }
   selection=${selection##*$'\n'}
   album_id=${selection%%$'\t'*}

   case "$album_id" in
     all)
       echo "Loading all matching albums..."
       if updated=$(python3 "$ALBUMS_HELPER" search --all -- "$query"); then
         quick_rows=$rows
         rows=$updated
         options=(--all)
       else
         sleep "$TERMINAL_MESSAGE_DURATION"
       fi
       ;;
     artist)
       if ! artists=$(python3 "$ALBUMS_HELPER" artists -- "$query"); then
         sleep "$TERMINAL_MESSAGE_DURATION"
         continue
       fi
       if [[ -z "$artists" ]]; then
         echo "No matching artists found."
         sleep "$TERMINAL_MESSAGE_DURATION"
         continue
       fi
       search_rows=$rows
       mode=artists
       ;;
     back)
       mode=artists
       ;;
     refresh)
       echo "Refreshing albums..."
       refresh_options=("${options[@]}")
       if [[ "$mode" == discography ]]; then refresh_options=(--all); fi
       if updated=$(python3 "$ALBUMS_HELPER" "$mode" "${refresh_options[@]}" --refresh -- "$target"); then
         rows=$updated
       else
         sleep "$TERMINAL_MESSAGE_DURATION"
       fi
       ;;
     MPRE*|OLAK*)
       if [[ "$album_id" == OLAK* ]]; then
         selected_playlist_id=$album_id
       elif ! selected_playlist_id=$(python3 "$ALBUMS_HELPER" playlist -- "$album_id"); then
         sleep "$TERMINAL_MESSAGE_DURATION"
         continue
       fi
       IFS=$'\t' read -r album_id selected_playlist_title _ <<< "$selection"
       selected_playlist_thumb_path=""
       browse_selected_playlist
       ;;
   esac
 done
}

function empty_query ()
{
 clear;
 echo -e "${Red}${ICON_QUIT}${normal} Selection cancelled...";
 sleep $TERMINAL_MESSAGE_DURATION;
}
###############################################################################
SHARE_DIR=$HOME/.local/share/keroro-search/png
NOTIFICATIONS_HELPER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/keroro-notifications.py"
ALBUMS_HELPER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/keroro-albums.py"
keroro_search_pid=$$
if command -v kitty >/dev/null 2>&1; then
    kitty_version=$(kitty -v|awk '{print $2}'|sed 's/0.//;s/\..*//')
else
    kitty_version=0
fi
export -f wait_for_thumbnail draw_preview print_centered_preview_text thumbnail_is_image draw_uber clear_image start_ueberzug finalise clean_upp draw_upp
load_config
export IMAGE_SUPPORT UEBERZUG_FIFO_KERORO_SEARCH SOCKET Green Yellow Red Magenta Cyan bold normal SHARE_DIR kitty_version
db=""
if [[ $IMAGE_SUPPORT == "ueberzugpp" ]];then trap exit_upp  HUP INT QUIT TERM EXIT ABRT ;clean_upp; fi
clear_image
while [ "$db" != "q" ]
do fzf_output=$({ print_menu_banner; echo -e " ${Red}${ICON_FEED}${normal}  ${Yellow}${bold}f${normal} ${Red}to browse Subscriptions Feed${normal}\n ${Red}${ICON_ALGORITHM}${normal}  ${Yellow}${bold}y${normal} ${Red}to browse YT Algorithm Feed${normal}\n ${Red}${ICON_NOTIFICATIONS}${normal}  ${Yellow}${bold}n${normal} ${Red}to browse YouTube Notifications${normal}\n ${Red}${ICON_PLAYLIST}${normal}  ${Yellow}${bold}t${normal} ${Red}to browse Your Playlists${normal}\n ${Green}${ICON_SEARCH}${normal}  ${Yellow}${bold}s${normal} ${Green}to Search for a key word/phrase${normal}\n ${Green}${ICON_REPEAT}${normal}  ${Yellow}${bold}r${normal} ${Green}to Repeat previous action${normal}\n ${Green}${ICON_CHANNEL}${normal}  ${Yellow}${bold}c${normal} ${Green}to select a Channel Feed${normal}\n ${Magenta}${ICON_LIKED}${normal}  ${Yellow}${bold}l${normal} ${Magenta}to browse your Liked Videos${normal}\n ${Magenta}${ICON_HISTORY}${normal}  ${Yellow}${bold}h${normal} ${Magenta}to browse your Watch History${normal}\n ${Magenta}${ICON_SEARCH_HISTORY}${normal}  ${Yellow}${bold}j${normal} ${Magenta}to browse your Search History${normal}\n ${Cyan}${ICON_MISC}${normal}  ${Yellow}${bold}m${normal} ${Cyan}for Miscellaneous Menu${normal}\n ${Cyan}${ICON_QUIT}${normal}  ${Yellow}${bold}q${normal} ${Cyan}to Quit${normal}"; } | fzf \
--preview-window=left,40% \
--preview='
    # figure out how much space we have for the picture
    hght=$(($FZF_PREVIEW_COLUMNS / 3));
    line="{}";
    # strip the ANSI colors so we can read the letter
    clean_line=$(echo "$line" | sed "s/\x1b\[[0-9;]*m//g");
    char="";
    # grab the menu key (like f, y, t)
    for word in $clean_line; do
        if [[ "$word" =~ ^[fyntserclhjmq]$ ]]; then
            char="$word";
            break;
        fi;
    done;
    img_path="$HOME/.local/share/keroro-search/menu/${char}.png";
    if [[ "$char" == "n" ]] && [[ ! -f "$img_path" ]]; then img_path="$SHARE_DIR/freetube.png"; fi;

    if [[ "$IMAGE_SUPPORT" == "kitty" ]]; then clear_image; fi;
    if [[ "$IMAGE_SUPPORT" == "ueberz"* ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;
    if [[ "$IMAGE_SUPPORT" == "kitty" ]]&&[[ $kitty_version -le 21 ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;

    # draw the picture if we find one
    if [[ -n "$char" ]] && [[ -f "$img_path" ]]; then
        draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$img_path";
    fi;
' \
--disabled \
--reverse \
--ansi \
--tiebreak=begin \
--border=rounded \
+i \
+m \
--nth=2.. \
--info=hidden \
--header-lines=5 \
--prompt="Enter:" \
--header-first --cycle \
--expect=A,B,C,D,E,F,G,H,I,J,K,L,M,N,O,P,Q,R,S,T,U,V,W,X,Y,Z,a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,r,s,t,u,v,w,x,y,z,1,2,3,4,5,6,7,8,9,0,enter )
   key_press=$(echo "$fzf_output" | head -n 1)
   if [[ "$key_press" == "enter" ]]; then
     db=$(echo "$fzf_output" | sed -n '2p' | awk '{print $2}')
   else
     db=$key_press
   fi
 YTDLP_MATCH_FILTER_ARG=""
 YTDLP_SORT_ARG=""
 case $db in
  "n") clear; browse_notifications ;;
  "f") clear;
     big_loop=1;
     ITEM=1;
     ITEM0=1;
     FEED="/feed/subscriptions";
     feed_cache=$(get_feed_cache_path)
     while [ $big_loop -eq 1 ];
     do fzf_header="${ICON_FEED} $(echo ${FEED^^}|sed 's/[\/\?=]/ /g') videos $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";

      if [ ! -f "$feed_cache" ]; then
          echo -e "${Gray}Fetching subscription feed, building cache...${normal}";
          declare -a feed_args=(
            --cookies-from-browser "$PREF_BROWSER"
            --flat-playlist
            --extractor-args "youtubetab:approximate_date"
            --playlist-start 1
            --playlist-end 200
            -j "https://www.youtube.com$FEED"
          )
          yt-dlp "${feed_args[@]}" > "$feed_cache"
      else
          echo -e "${Gray}Loading subscription feed from cache...${normal}";
      fi

      # Slice the right page from cache
      slice_start=$(($ITEM0 - 1))
      jq -s ".[${slice_start}:${slice_start}+${LIST_LENGTH}] | .[]" \
          "$feed_cache" \
          > "$HOME/.cache/keroro-search/json/video_search.json"

      get_data;
      small_loop=1;
      while [ $small_loop -eq 1 ];
      do select_video ;
       if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
       if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
       if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
      done;
     done;
     clear;clear_image;
  ;;
  "y") clear;
     big_loop=1;
     ITEM=1;
     ITEM0=1;
     FEED="";
     algorithm_cache=$(get_algorithm_cache_path)
     while [ $big_loop -eq 1 ];
     do fzf_header="${ICON_ALGORITHM} YT algorithm suggestions, videos $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";

      if [ ! -f "$algorithm_cache" ]; then
          echo -e "${Gray}Fetching algorithm feed, building cache...${normal}";
          declare -a algo_args=(
            --cookies-from-browser "$PREF_BROWSER"
            --flat-playlist
            --extractor-args "youtubetab:approximate_date"
            --playlist-start 1
            --playlist-end 200
            -j "https://www.youtube.com"
          )
          yt-dlp "${algo_args[@]}" > "$algorithm_cache"
      else
          echo -e "${Gray}Loading algorithm feed from cache...${normal}";
      fi

      # Slice the right page from cache
      slice_start=$(($ITEM0 - 1))
      jq -s ".[${slice_start}:${slice_start}+${LIST_LENGTH}] | .[]" \
          "$algorithm_cache" \
          > "$HOME/.cache/keroro-search/json/video_search.json"

      get_data;
      small_loop=1;
      while [ $small_loop -eq 1 ];
      do select_video ;
       if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
       if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
       if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
      done;
     done;
     clear;
  ;;
  "t") clear;
     # --- STAGE 1: Select a Playlist ---
     echo -e "${Gray}Downloading playlist feed...${normal}";
     yt-dlp --ignore-errors --cookies-from-browser "$PREF_BROWSER" --flat-playlist -j "https://www.youtube.com/feed/playlists" > "$HOME/.cache/keroro-search/json/playlist_list.json" 2>/dev/null
     echo -e "${Gray}Completed.${normal}";

     jq -r '.id' "$HOME/.cache/keroro-search/json/playlist_list.json" > "$HOME/.cache/keroro-search/search/video/playlist_ids.txt"
     jq -r '.title' "$HOME/.cache/keroro-search/json/playlist_list.json" > "$HOME/.cache/keroro-search/search/video/playlist_titles.txt"
     jq -r '.video_count' "$HOME/.cache/keroro-search/json/playlist_list.json" > "$HOME/.cache/keroro-search/search/video/playlist_counts.txt"
     jq -r '.thumbnails[0].url' "$HOME/.cache/keroro-search/json/playlist_list.json" > "$HOME/.cache/keroro-search/search/video/playlist_thumbs.txt"

     if [ -f "$HOME/.cache/keroro-search/playlists/saved_playlists.txt" ]; then
         while IFS=$'\t' read -r p_id p_title; do
             if [[ -n "$p_id" ]]; then
                 echo "$p_id" >> "$HOME/.cache/keroro-search/search/video/playlist_ids.txt"
                 echo "$p_title" >> "$HOME/.cache/keroro-search/search/video/playlist_titles.txt"
                 echo "Local" >> "$HOME/.cache/keroro-search/search/video/playlist_counts.txt"
                 echo "null" >> "$HOME/.cache/keroro-search/search/video/playlist_thumbs.txt"
             fi
         done < "$HOME/.cache/keroro-search/playlists/saved_playlists.txt"
     fi

     # Create download list for playlist thumbnails
     cat /dev/null > "$HOME/.cache/keroro-search/search/video/playlist_thumb_downloads.txt"
     i=1
     playlist_count=$(wc -l < "$HOME/.cache/keroro-search/search/video/playlist_ids.txt")
     while [ $i -le $playlist_count ]; do
       playlist_id=$(sed -n "${i}p" "$HOME/.cache/keroro-search/search/video/playlist_ids.txt")
       img_path="$HOME/.cache/keroro-search/jpg/playlist-${playlist_id}.jpg"
       if [ ! -f "$img_path" ]; then
         thumb_url=$(sed -n "${i}p" "$HOME/.cache/keroro-search/search/video/playlist_thumbs.txt")
         if [[ -n "$thumb_url" ]] && [[ "$thumb_url" != "null" ]]; then
           echo "url = \"$thumb_url\"" >> "$HOME/.cache/keroro-search/search/video/playlist_thumb_downloads.txt"
           echo "output = \"$img_path\"" >> "$HOME/.cache/keroro-search/search/video/playlist_thumb_downloads.txt"
         fi
       fi
       ((i++))
     done
     # Start background download only if there are thumbnails to download
     if [ -s "$HOME/.cache/keroro-search/search/video/playlist_thumb_downloads.txt" ]; then
       curl -s -K "$HOME/.cache/keroro-search/search/video/playlist_thumb_downloads.txt"
     fi

     # Add an abort option to the list
     echo "Abort Selection" > "$HOME/.cache/keroro-search/search/video/playlist_titles_with_abort.txt"
     cat "$HOME/.cache/keroro-search/search/video/playlist_titles.txt" >> "$HOME/.cache/keroro-search/search/video/playlist_titles_with_abort.txt"

     # Use fzf to get the line number directly
     selected_index=$(cat -n "$HOME/.cache/keroro-search/search/video/playlist_titles_with_abort.txt" | fzf \
        --ansi \
        --layout=reverse \
        --prompt="$ICON_PLAYLIST Select Playlist: " \
        --header="$ICON_PLAYLIST Your Playlists" \
        --color=prompt:magenta \
        --preview-window=left,40% \
        --cycle \
        --preview='\
            hght=$(($FZF_PREVIEW_COLUMNS /3));\
            if [[ "$IMAGE_SUPPORT" == "ueberz"* ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
            if [[ "$IMAGE_SUPPORT" == "kitty" ]]&&[[ $kitty_version -le 21 ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
            i=$(echo {} | awk "{print \$1}");\
            if [[ $i -eq 1 ]]; then\
                draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/abort.png;\
                printf "\n";\
                print_centered_preview_text "Return to the main menu.";\
            else\
                preview_i=$((i - 1));\
                playlist_id=$(sed -n "${preview_i}p" "$HOME/.cache/keroro-search/search/video/playlist_ids.txt");\
                img_path="$HOME/.cache/keroro-search/jpg/playlist-${playlist_id}.jpg";\
                \
                if [ -f "$img_path" ]; then\
                    draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$img_path";\
                fi;\
                TITLE=$(sed -n "${preview_i}p" "$HOME/.cache/keroro-search/search/video/playlist_titles.txt");\
                COUNT=$(sed -n "${preview_i}p" "$HOME/.cache/keroro-search/search/video/playlist_counts.txt");\
                printf "\033[30m";\
                for ((column=0; column<FZF_PREVIEW_COLUMNS; column++)); do printf "─"; done;\
                printf "\033[m\n\n";\
                print_centered_preview_text "$TITLE" "\033[33m";\
                printf "\n";\
                print_centered_preview_text "Video Count: $COUNT";\
            fi\
        ' | awk '{print $1}' ); clear_image;

     # Abort if nothing selected or "Abort" is chosen (line 1)
     if [[ -z "$selected_index" ]] || [[ "$selected_index" -eq 1 ]]; then
         clear;
         continue;
     fi

     # fix the index for the abort line
     actual_index=$((selected_index - 1))
     selected_playlist_id=$(sed -n "${actual_index}p" "$HOME/.cache/keroro-search/search/video/playlist_ids.txt")
     selected_playlist_title=$(sed -n "${actual_index}p" "$HOME/.cache/keroro-search/search/video/playlist_titles.txt")
     selected_playlist_thumb_path="$HOME/.cache/keroro-search/jpg/playlist-${selected_playlist_id}.jpg"

     # --- STAGE 2: Browse Videos in the Selected Playlist (with Caching) ---
     generic_cache_file="$HOME/.cache/keroro-search/json/video_search.json"
     
     big_loop=1;
     ITEM=1;
     ITEM0=1;
     FEED="/playlist?list=$selected_playlist_id";

     while [ $big_loop -eq 1 ]; do
        fzf_header="$ICON_PLAYLIST Playlist: $selected_playlist_title | Videos $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";
        
        # Use a unique cache file for each page, based on the starting item number
        video_cache_file="$HOME/.cache/keroro-search/json/playlist-${selected_playlist_id}-p${ITEM}.json"

        # If a cache file exists but is empty, remove it to force a refresh.
        if [ -f "$video_cache_file" ] && [ ! -s "$video_cache_file" ]; then
            rm "$video_cache_file"
        fi

        if [ -f "$video_cache_file" ]; then
            echo -e "${Gray}Loading playlist page from cache...${normal}";
            cp "$video_cache_file" "$generic_cache_file"
        else
            # Fetch from network
            echo -e "${Gray}Fetching playlist page, creating cache...${normal}";
            get_playlist_videos_json; # Fetches and writes to generic_cache_file
            # Only create a cache file if the download was successful (file is not empty)
            if [ -s "$generic_cache_file" ]; then
                cp "$generic_cache_file" "$video_cache_file" # Save the fetched data
            fi
        fi

        get_data;
        
        small_loop=1;
        while [ $small_loop -eq 1 ];
        do select_video ;
         if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
         if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
         if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
        done;
     done;
     clear;
  ;;
  "s") clear;
     album_query=""
     while true; do
       fzf_status=0
       fzf_output="$(fzf --layout=reverse --ansi --cycle --print-query --prompt="${ICON_SEARCH} Search YT: " --color=prompt:magenta --header "${ICON_INFO} Type a keyword and press ENTER to search or CTRL-E to use the exact query" --expect=ctrl-e --query="$album_query" < <(
         tac "$HOME/.cache/keroro-search/history/search_history.txt" 2>/dev/null | sed 's/+/ /g' | awk '!seen[$0]++'
       ))" || fzf_status=$?
       # fzf still prints the query when an accepted search has no history match.
       if (( fzf_status != 0 && fzf_status != 1 )); then
         continue 2
       fi
       key="$(echo "$fzf_output" | sed -n '2p')"

       if [[ "$key" == "ctrl-e" || "$fzf_status" == 1 ]]; then
         P="$(echo "$fzf_output" | head -n 1)"
       else
         # User pressed Enter, use the selection (last line)
         P="$(echo "$fzf_output" | tail -n 1)"
       fi
       if [[ -z "$P" ]]; then
         empty_query
         continue 2
       fi
       P_for_history=${P// /+}
       if [ -f "$HOME/.cache/keroro-search/history/search_history.txt" ]; then
         grep -Fxv "${P_for_history}" "$HOME/.cache/keroro-search/history/search_history.txt" > "$HOME/.cache/keroro-search/history/search_history.tmp" || true
         mv "$HOME/.cache/keroro-search/history/search_history.tmp" "$HOME/.cache/keroro-search/history/search_history.txt"
       fi
       echo "$P_for_history" >> "$HOME/.cache/keroro-search/history/search_history.txt"

       album_query="$P"
       P=${P// /+}

       while true; do
         if ! search_type_prompt="$(echo -e "${Cyan}${ICON_SELECT_VIDEO}${normal} Search for Videos\n${Cyan}${ICON_PLAYLIST}${normal} Search for Playlists\n${Cyan}${ICON_PLAY_AUDIO}${normal} Search for Albums\n${Cyan}${ICON_CHANNEL}${normal} Search for Channels\n${Red}${ICON_MAIN_MENU}${normal} Back to Main Menu"| run_fzf "Select Search Type ")"; then
             break
         fi

         if [[ "$search_type_prompt" == *"Back to Main Menu"* ]]; then
             continue 3
         fi
         if [[ "$search_type_prompt" == *"Search for Albums"* ]]; then
             select_album "$album_query"
         else
             break 2
         fi
       done
     done

      if [[ "$search_type_prompt" == *"Search for Playlists"* ]]; then
          FILTER="&sp=EgIQAw%3D%3D"
          FILT_PROMPT="Search for playlist"
      elif [[ "$search_type_prompt" == *"Search for Channels"* ]]; then
          FILTER="&sp=EgIQAg%3D%3D"
          FILT_PROMPT="Search for channel"
      else
          # Step 1: Get duration filter
          duration_choice=$(select_duration_filter)
          if [[ "$duration_choice" == "back" ]]; then
              clear
              continue
          fi

          # Step 2: Get sort order
          sort_choice=$(select_sort_order)
          if [[ "$sort_choice" == "back" ]]; then
              clear
              continue
          fi

          # Step 3: Determine the final SP code based on the two choices
          case "$duration_choice" in
              "any")
                  case "$sort_choice" in
                      "relevance") FILTER="&sp=EgQQARgE"; YTDLP_SORT_ARG="";;
                      "date")      FILTER="&sp=CAISAhAB"; YTDLP_SORT_ARG="date";;
                      "views")     FILTER="&sp=CAMSAhAB"; YTDLP_SORT_ARG="";;
                      "rating")    FILTER="&sp=CAESAhAB"; YTDLP_SORT_ARG="";;
                  esac
                  ;;
              "short")
                  YTDLP_MATCH_FILTER_ARG="duration <= 240"
                  case "$sort_choice" in
                      "relevance") FILTER="&sp=EgQQARgB"; YTDLP_SORT_ARG="";;
                      "date")      FILTER="&sp=CAISBEgQQARgB"; YTDLP_SORT_ARG="date";;
                      "views")     FILTER="&sp=CAMSBEgQQARgB"; YTDLP_SORT_ARG="";;
                      "rating")    FILTER="&sp=CAESBEgQQARgB"; YTDLP_SORT_ARG="";;
                  esac
                  ;;
              "medium")
                  YTDLP_MATCH_FILTER_ARG="duration >= 240 & duration <= 1200"
                  case "$sort_choice" in
                      "relevance") FILTER="&sp=EgQQARgD"; YTDLP_SORT_ARG="";;
                      "date")      FILTER="&sp=CAISBEgQQARgD"; YTDLP_SORT_ARG="date";;
                      "views")     FILTER="&sp=CAMSBEgQQARgD"; YTDLP_SORT_ARG="";;
                      "rating")    FILTER="&sp=CAESBEgQQARgD"; YTDLP_SORT_ARG="";;
                  esac
                  ;;
              "long")
                  YTDLP_MATCH_FILTER_ARG="duration > 1200"
                  case "$sort_choice" in
                      "relevance") FILTER="&sp=EgQQARgC"; YTDLP_SORT_ARG="";;
                      "date")      FILTER="&sp=CAISBEgQQARgC"; YTDLP_SORT_ARG="date";;
                      "views")     FILTER="&sp=CAMSBEgQQARgC"; YTDLP_SORT_ARG="";;
                      "rating")    FILTER="&sp=CAESBEgQQARgC"; YTDLP_SORT_ARG="";;
                  esac
                  ;;
          esac
          FILT_PROMPT="Search"
      fi

      if [[ "$FILT_PROMPT" == "Search for playlist" ]]; then
            ITEM=1
            ITEM0=1
            FEED="/results?search_query=$P$FILTER"
            get_feed_json
            get_data

            fzf_header="$ICON_PLAYLIST Select a playlist to browse"
            select_video
            if [[ "$TITLE" == "Abort Selection" || "$TITLE" == "Next Page" || "$TITLE" == "Previous Page" ]]; then
                continue
            fi
            selected_playlist_id=$(echo "$play_now" | sed 's/.*list=//')
            selected_playlist_title=$TITLE
            selected_playlist_thumb_path="$notification_img"
        browse_selected_playlist
      elif [[ "$FILT_PROMPT" == *"Search for channel"* ]]; then
        # Logic for searching for channels and selecting one to browse
        repeat_channel_search=1;
        ITEM=1;
        FEED="/results?search_query=$P$FILTER";
        while [ $repeat_channel_search -eq 1 ]; do
          fzf_header="$(echo ${FEED^^}|sed 's/&SP=.*$//;s/^.*SEARCH_QUERY=/search: /;s/[\/\?=&+]/ /g') channels: $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";
          ITEM0=$ITEM;
          echo -e "${Gray}Downloading $FEED...${normal}";
          yt-dlp --cookies-from-browser $PREF_BROWSER --flat-playlist --playlist-start $ITEM --playlist-end $(($ITEM + $(($LIST_LENGTH - 1)))) -j "https://www.youtube.com$FEED" > $HOME/.cache/keroro-search/json/channel_search.json

          jq '.channel_id // .id // .uploader_id // empty' $HOME/.cache/keroro-search/json/channel_search.json | sed 's/"//g' > $HOME/.cache/keroro-search/search/channels/ids.txt;
          jq '.title // .uploader // .channel // empty' $HOME/.cache/keroro-search/json/channel_search.json | sed 's/"//g' > $HOME/.cache/keroro-search/search/channels/titles.txt;
          jq '.description // ""' $HOME/.cache/keroro-search/json/channel_search.json | sed 's/"//g' > $HOME/.cache/keroro-search/search/channels/descriptions.txt;
          jq '.channel_follower_count // .subscriber_count // ""' $HOME/.cache/keroro-search/json/channel_search.json | sed 's/"//g' > $HOME/.cache/keroro-search/search/channels/subscribers.txt;
          jq '([.thumbnails[]? | select(.height != null)] | last.url) // .thumbnails[0].url // ""' $HOME/.cache/keroro-search/json/channel_search.json | sed 's/"//g' > $HOME/.cache/keroro-search/search/channels/img_urls.txt;

          cat /dev/null > $HOME/.cache/keroro-search/search/channels/thumbnails.txt;
          i=1;
          while [ $i -le $(cat $HOME/.cache/keroro-search/search/channels/ids.txt | wc -l) ]; do
            img_url="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/img_urls.txt)"
            if [[ "$img_url" == "//"* ]]; then img_url="https:$img_url"; fi
            echo "url = \"$img_url\"" >> $HOME/.cache/keroro-search/search/channels/thumbnails.txt;
            echo "output = \"$HOME/.cache/keroro-search/jpg/$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt).jpg\"" >> $HOME/.cache/keroro-search/search/channels/thumbnails.txt;
            ((i++));
          done;
          curl -s -K $HOME/.cache/keroro-search/search/channels/thumbnails.txt 2>/dev/null &

          if [ $ITEM -gt 1 ]; then echo -e "${Yellow}Previous Page${normal}" >> $HOME/.cache/keroro-search/search/channels/titles.txt; fi;
          if [ $(cat $HOME/.cache/keroro-search/search/channels/ids.txt | wc -l) -ge $LIST_LENGTH ]; then echo -e "${Green}Next Page${normal}" >> $HOME/.cache/keroro-search/search/channels/titles.txt; fi;
          echo -e "${Red}Abort Selection${normal}" >> $HOME/.cache/keroro-search/search/channels/titles.txt;

          CHAN=" $( (cat -n $HOME/.cache/keroro-search/search/channels/titles.txt | sed 's/^. *//g' | fzf \
          --info=hidden --layout=reverse --ansi --height=100% --prompt="$ICON_CHANNEL Select Channel: " \
          --header="$fzf_header" --preview-window=left,50% --bind=right:accept --expect=shift-left,shift-right \
          --tabstop=1 --no-margin +m -i --exact --cycle \
          --preview='hght=$(($FZF_PREVIEW_COLUMNS /3));\
          if [[ "$IMAGE_SUPPORT" == "kitty" ]];then clear_image;fi;\
          i=$(echo {}|sed "s/\\t.*$//g");\
          echo $i>$HOME/.cache/keroro-search/search/channels/index.txt;\
          if [[ "$IMAGE_SUPPORT" == "ueberz"* ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;\
          TITLE_WITH_COLOR="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/titles.txt)";\
          TITLE=$(echo "$TITLE_WITH_COLOR" | sed "s/\x1b\[[0-9;]*m//g");\
          if [[ "$TITLE" == "Previous Page" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/previous.png;\
          elif [[ "$TITLE" == "Next Page" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/next.png;\
          elif [[ "$TITLE" == "Abort Selection" ]];then draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/abort.png;\
          else draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$HOME/.cache/keroro-search/jpg/$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt).jpg";fi;\
          ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";\
          echo -e "\n\e[33m$TITLE_WITH_COLOR\e[m"|fold -w $FZF_PREVIEW_COLUMNS -s;\
          if [[ $TITLE != "Abort Selection" ]]&&[[ $TITLE != "Next Page" ]]&&[[ $TITLE != "Previous Page" ]];then \
          SUBS="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/subscribers.txt)";\
          echo -e "\n\e[32mSubscribers: \e[36m$SUBS\e[m";\
          DESCRIPTION="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/descriptions.txt)";\
          echo -e "\n\x1b[38;5;250m$DESCRIPTION\e[m"|fold -w $FZF_PREVIEW_COLUMNS -s; fi;' ) || true )";

          clear_image;
          i=$(cat $HOME/.cache/keroro-search/search/channels/index.txt 2>/dev/null || echo 1);
          NAME=$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/titles.txt 2>/dev/null | sed 's/\[[0-9;]*m//g');
          if [[ $CHAN == " " ]] || [[ -z "$NAME" ]]; then NAME="Abort Selection"; clear; fi;
          if [ $ITEM -ge $LIST_LENGTH ]&&[[ $CHAN == *"shift-left"* ]]; then NAME="Previous Page"; fi;
          if [ $ITEM -le $LIST_LENGTH ]&&[[ $CHAN == *"shift-left"* ]]; then NAME="Abort Selection"; fi;
          if [[ $CHAN == *"shift-right"* ]]; then NAME="Next Page"; fi;
          if [[ "$NAME" == "Next Page" ]]; then ITEM=$(($ITEM + $LIST_LENGTH)); fi;
          if [[ "$NAME" == "Previous Page" ]]; then ITEM=$(($ITEM - $LIST_LENGTH)); fi;
          if [[ "$NAME" == "Abort Selection" ]]; then repeat_channel_search=0; fi;
          if [[ "$NAME" != "Abort Selection" ]]&&[[ "$NAME" != "Next Page" ]]&&[[ "$NAME" != "Previous Page" ]]; then
              selected_channel_id="$(sed -n "${i}p" $HOME/.cache/keroro-search/search/channels/ids.txt)";
              channel_name="$NAME";
              P="$selected_channel_id";
              repeat_channel_search=0;
              channel_feed;
          fi;
        done
      else
        # Original logic for normal video search
        big_loop=1;
        ITEM=1;
        ITEM0=1;
        FEED="/results?search_query=""$P""$FILTER";
        while [ $big_loop -eq 1 ];
        do fzf_header="${ICON_SEARCH} Search: $(echo ${FEED^^}|sed 's/&SP=.*$//;s/^.*SEARCH_QUERY=//;s/[\/\?=&+]/ /g') videos: $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";
         get_feed_json;
         get_data;
         small_loop=1;
         while [ $small_loop -eq 1 ];
         do select_video ;
          if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
          if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
          if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
         done;
        done;
      fi;
     clear;
  ;;
  "r") clear;
     db="$(head -1 $HOME/.cache/keroro-search/history/last_action.txt)";
     ITEM="$(sed -n "2p" $HOME/.cache/keroro-search/history/last_action.txt)";
     ITEM0="$(sed -n "3p" $HOME/.cache/keroro-search/history/last_action.txt)";
     FEED="$(sed -n "4p" $HOME/.cache/keroro-search/history/last_action.txt)";
     fzf_header="$(sed -n "5p" $HOME/.cache/keroro-search/history/last_action.txt)";
     if [[ "$FEED" == "NOTIFICATIONS_INBOX" ]]; then
       db="n"
       browse_notifications "$ITEM"
       continue
     fi
     big_loop=1;
     first=1;
     while [ $big_loop -eq 1 ];
     do if [ $first -eq 0 ];then fzf_header="$(echo ${FEED^^}|sed 's/&SP=.*$//;s/^.*SEARCH_QUERY=/search: /;s/[\/\?=]/ /g') videos $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";get_feed_json;get_data;fi;
        small_loop=1;
        while [ $small_loop -eq 1 ];
        do select_video ;
         first=0;
         if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
         if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
         if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
        done;
        first=0;
     done;
     clear;
  ;;
  "c") clear;
     c_loop=1
     while [[ $c_loop -eq 1 ]]; do
       channel_search="";
       if [[ -f $HOME/.cache/keroro-search/subscriptions/subscriptions.txt ]];
       then channel_search=yes;
       else echo -e " ${Yellow}There are no subscriptions locally imported from YouTube. Do you wish to import your subscriptions now?(Y/y)";
        read -N 1 import_subs_prompt ;echo;
        if [[ $import_subs_prompt == Y ]]||[[ $import_subs_prompt == y ]];
        then import_subscriptions;channel_search=yes;
        else channel_search=no; c_loop=0;
        fi;
       fi;

       if [[ $channel_search == yes ]];
       then
        selected_line="$( (echo -e "back_to_menu ${Cyan}${ICON_BACK} Back to Main Menu${normal}"; cat "$HOME/.cache/keroro-search/subscriptions/subscriptions.txt") | fzf \
          --ansi \
          --layout=reverse \
          --height=100% \
          --prompt="$ICON_CHANNEL Select channel: " \
          --with-nth=2.. \
          --color=prompt:magenta \
          --preview-window=left,40% \
          --preview='
              hght=$(($FZF_PREVIEW_COLUMNS / 3));
              line={};
              clean_line=$(printf "%s\n" "$line" | sed "s/\x1b\[[0-9;]*m//g");
              channel_id=${clean_line%% *};
              channel_name=${clean_line#* };
              img_path="$HOME/.cache/keroro-search/subscriptions/jpg/${channel_id}.jpg";

              if [[ "$IMAGE_SUPPORT" == "kitty" ]]; then clear_image; fi;
              if [[ "$IMAGE_SUPPORT" == "ueberz"* ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;
              if [[ "$IMAGE_SUPPORT" == "kitty" ]]&&[[ $kitty_version -le 21 ]];then ll=0; while [ $ll -le $hght ];do echo "";((ll++));done;fi;

              if [[ "$channel_id" == "back_to_menu" ]]; then
                  draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/abort.png;
              elif [[ -f "$img_path" && ( "$IMAGE_SUPPORT" == ueberzug || "$IMAGE_SUPPORT" == ueberzugpp ) ]]; then
                  # Ueberzug can leave small avatars at their native pixel size.
                  read -r iw ih < <(identify -ping -format "%w %h\n" "${img_path}[0]" 2>/dev/null)
                  if (( iw <= 0 || ih <= 0 )); then iw=176; ih=176; fi
                  # Query the terminal geometry, falling back to 10x22 px cells.
                  read -r cw ch < <(python3 -c "
import fcntl, struct, termios
with open(\"/dev/tty\", \"rb\", buffering=0) as tty:
    rows, cols, width, height = struct.unpack(\"4H\", fcntl.ioctl(tty, termios.TIOCGWINSZ, bytes(8)))
    if cols and rows and width and height:
        print(width // cols, height // rows)
" 2>/dev/null)
                  if (( cw <= 0 || ch <= 0 )); then cw=10; ch=22; fi
                  if (( iw > FZF_PREVIEW_COLUMNS * cw )); then
                      ih=$((ih * FZF_PREVIEW_COLUMNS * cw / iw))
                      iw=$((FZF_PREVIEW_COLUMNS * cw))
                  fi
                  if (( ih > hght * ch )); then
                      iw=$((iw * hght * ch / ih))
                      ih=$((hght * ch))
                  fi
                  w=$(((iw + cw - 1) / cw))
                  h=$(((ih + ch - 1) / ch))
                  (( w > 0 )) || w=1
                  (( h > 0 )) || h=1
                  x=$(( ${FZF_PREVIEW_LEFT:-1} + (FZF_PREVIEW_COLUMNS * cw - iw + cw) / (2 * cw) ))
                  y=$(( ${FZF_PREVIEW_TOP:-1} + ((hght + 1) * ch - ih + ch) / (2 * ch) ))
                  if [[ "$IMAGE_SUPPORT" == ueberzugpp ]]; then
                      # Coordinates already include the pane origin, so skip draw_upp padding.
                      ueberzugpp cmd -s "$SOCKET" -i fzfpreview -a add \
                          -x "$x" -y "$y" --max-width "$w" --max-height "$h" -f "$img_path"
                  else
                      draw_uber "$x" "$y" "$w" "$h" "$img_path"
                  fi
              elif [ -f "$img_path" ]; then
                  draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$img_path";
              else
                  draw_preview 1 1 $FZF_PREVIEW_COLUMNS $hght "$SHARE_DIR"/freetube.png;
              fi;

              ll=1; echo -ne "\e[30m"; while [ $ll -le $FZF_PREVIEW_COLUMNS ];do echo -n -e "─";((ll++));done;echo -e "\e[m";
              printf "\n";
              print_centered_preview_text "$channel_name" "\033[33m";
          ' || true
        )";
        clear_image;

        if [[ -z "$selected_line" ]]; then
          # User pressed ESC in channel list, so exit to main menu
          c_loop=0
        else
          clean_line=$(echo "$selected_line" | sed "s/\x1b\[[0-9;]*m//g");
          P=$(echo "$clean_line" | awk '{print $1}');
          if [[ "$P" == "back_to_menu" ]]; then
            # User selected "Back to Main Menu" in channel list
            c_loop=0
          else
            # User selected a channel, show its feed
            channel_name=$(echo "$clean_line" | cut -d' ' -f2-);
            echo -e "${Gray}Selected channel: $channel_name"${normal};
            channel_feed;
            # After channel_feed returns (e.g., from ESC in video list),
            # this loop will iterate again, showing the channel list.
          fi
        fi;
       else
         # This case is for when channel_search is not "yes".
         c_loop=0
       fi;
     done;
     clear; # Clean up screen before showing main menu again
  ;;
  "h") clear;
     if ! select_saved_video "$HOME/.cache/keroro-search/history/watch_history.txt" "$ICON_HISTORY Select previous video " "Main Menu"; then
      empty_query
     else
      notification_img="$HOME/.cache/keroro-search/jpg/img-"${play_now##*=}".jpg";
      select_action;
     fi;
     clear;
  ;;
  "j") clear;
     P="$(echo -e "${Cyan}${ICON_BACK}${Red} Back to Main Menu${normal}\n$(tac $HOME/.cache/keroro-search/history/search_history.txt|sed 's/+/ /g;s/\//')"| run_fzf "$ICON_SEARCH_HISTORY Select key word/phrase " || true)";
     if [[ "$P" == *"${ICON_BACK} Back to Main Menu"*  ]]||[[ -z "$P" ]];
     then empty_query;
     else P=${P// /+};
      big_loop=1;
      ITEM=1;
      ITEM0=$ITEM;
      search_filter;
      FEED="/results?search_query=""$P""$FILTER";
      while [ $big_loop -eq 1 ];
              do fzf_header="$(echo "$FILT_PROMPT"|sed 's/ .*/ /')""$(echo ${FEED^^}|sed 's/&SP=.*$//;s/^.*SEARCH_QUERY=/search: /g;s/[\/\?=&+]/ /g') videos: $ITEM to $(($ITEM + $(($LIST_LENGTH - 1))))";       get_feed_json;
       get_data;
       small_loop=1;
       while [ $small_loop -eq 1 ];
       do select_video ;
        if [[ "$TITLE" == "Next Page" ]]||[[ "$TITLE" == "Previous Page" ]];then small_loop=0;fi;
        if [[ "$TITLE" == "Abort Selection" ]];then small_loop=0;big_loop=0;fi;
        if [[ "$TITLE" != "Abort Selection" ]]&&[[ "$TITLE" != "Next Page" ]]&&[[ "$TITLE" != "Previous Page" ]];then select_action;fi;
       done;
      done;
      fi;
     clear;
  ;;
  "l") clear;
     if ! select_saved_video "$HOME/.cache/keroro-search/history/liked.txt" "❤️ Select liked video " "Main Menu"; then
      empty_query
     else
      notification_img="$HOME/.cache/keroro-search/jpg/img-"${play_now##*=}".jpg";
      select_action;
     fi;
     clear;
  ;;
  "m") clear;misc_menu;
  ;;
  "q") notify $NOTIFICATION_DURATION "$SHARE_DIR"/freetube.png "Exited keroro-search";
  ;;
  *)clear;echo -e "\n${Yellow}${bold}$db${normal} is an invalid key, please try again.\n";sleep $TERMINAL_MESSAGE_DURATION;
  ;;
 esac
done
