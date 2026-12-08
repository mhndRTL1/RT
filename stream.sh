#!/bin/bash
set +m

# ═══════════════════════════════════════════════════
#  SXB Broadcast — V23 (20m Timeout + Smart Handoff)
# ═══════════════════════════════════════════════════

STREAMER="drb7h"
TITLE_AR="بث دربحه"
SUBTITLE_AR="تكبيس عشان البث يستمر وما ينحضر"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

RESTREAM_KEY="${RESTREAM_KEY:-re_12688978_event4bf619a154df42af8e26e9da0d357d80}"
[ -z "$RESTREAM_KEY" ] && { echo "❌ مفتاح Restream فارغ"; exit 1; }

RESTREAM_URL="rtmp://live.restream.io/live/$RESTREAM_KEY"
WORKDIR="/tmp/standby_sxb"
mkdir -p "$WORKDIR"

# ⬇️⬇️⬇️ مدة الانتظار (1200 ثانية = 20 دقيقة) ⬇️⬇️⬇️
MAX_OFFLINE=1200 

# 1. تصميم الخلفية (بنفسجي وذهبي)
if [ ! -f "$WORKDIR/standby_bg.png" ]; then
    echo "🎨 تصميم الخلفية..."
    cat > /tmp/make_bg.py <<'PYEOF'
from PIL import Image, ImageDraw, ImageFilter

W, H = 1920, 1080
WORKDIR = "/tmp/standby_sxb"

bg = Image.new("RGB", (W, H), (15, 0, 25))

glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
gd = ImageDraw.Draw(glow)
gd.ellipse([-200, -200, 500, 500], fill=(255, 215, 0, 50)) 
gd.ellipse([W-500, H-500, W+200, H+200], fill=(255, 215, 0, 50)) 
glow = glow.filter(ImageFilter.GaussianBlur(300))
bg = bg.convert("RGBA")
bg = Image.alpha_composite(bg, glow)

grid = Image.new("RGBA", (W, H), (0, 0, 0, 0))
gd = ImageDraw.Draw(grid)
for x in range(0, W, 100): gd.line([(x,0),(x,H)], fill=(255, 215, 0, 6), width=1)
for y in range(0, H, 100): gd.line([(0,y),(W,y)], fill=(255, 215, 0, 6), width=1)
bg = Image.alpha_composite(bg, grid)

bg.convert("RGB").save(f"{WORKDIR}/standby_bg.png")
PYEOF
    python3 /tmp/make_bg.py
fi

echo "$TITLE_AR" > "$WORKDIR/title.txt"
echo "جاري انتظار عودة البث..." > "$WORKDIR/sub.txt"

# 2. منطق التسليم والتسلّم
echo "🔍 البحث عن رنات قديمة شغالة..."
OLD_RUNS=$(gh run list --workflow="stream.yml" --status=in_progress --json databaseId --jq '.[].databaseId' 2>/dev/null | awk -v m="$GITHUB_RUN_ID" '$1 != m')

if [ -n "$OLD_RUNS" ]; then
    for R in $OLD_RUNS; do
        echo "🔪 جاري إلغاء الرون القديم: $R"
        timeout 10 gh run cancel "$R" 2>/dev/null || true
    done
    echo "⏳ انتظار إغلاق الرون القديم بالكامل..."
    for i in {1..30}; do
        STILL_RUNNING=$(gh run list --workflow="stream.yml" --status=in_progress --json databaseId --jq '.[].databaseId' 2>/dev/null | awk -v m="$GITHUB_RUN_ID" '$1 != m')
        if [ -z "$STILL_RUNNING" ]; then break; fi
        sleep 1
    done
    sleep 3
fi

LIVE_PID=""
STANDBY_PID=""

kill_all() {
    if [ -n "$LIVE_PID" ]; then
        kill -TERM "$LIVE_PID" 2>/dev/null
        wait "$LIVE_PID" 2>/dev/null
        LIVE_PID=""
    fi
    if [ -n "$STANDBY_PID" ]; then
        kill -TERM "$STANDBY_PID" 2>/dev/null
        wait "$STANDBY_PID" 2>/dev/null
        STANDBY_PID=""
    fi
    pkill -P $$ 2>/dev/null
}

start_live() {
    echo "🔴 بث مباشر: $STREAMER"
    (
        streamlink --http-header "User-Agent=$UA" "https://kick.com/$STREAMER" best --stdout 2>/dev/null | \
        ffmpeg -hide_banner -loglevel warning -nostdin \
            -thread_queue_size 512 -fflags +genpts+discardcorrupt -err_detect ignore_err \
            -i pipe:0 -c:v copy -c:a aac -b:a 160k -ar 44100 -ac 2 \
            -max_muxing_queue_size 4096 -flvflags no_duration_filesize \
            -f flv "$RESTREAM_URL"
    ) >/dev/null 2>&1 &
    LIVE_PID=$!
}

start_standby() {
    local REMAINING=$1
    echo "⏳ شاشة انتظار (متبقي: $REMAINING ثانية)..."
    ffmpeg -hide_banner -loglevel warning -nostdin \
        -re -loop 1 -i "$WORKDIR/standby_bg.png" \
        -f lavfi -i "anullsrc=r=44100:cl=stereo" \
        -vf "drawtext=fontfile=$HOME/.fonts/Orbitron-Bold.ttf:text='$STREAMER':fontcolor=#FFD700:fontsize=160:x=(w-text_w)/2:y=(h/2)-150:borderw=4:bordercolor=black, \
             drawtext=fontfile=$HOME/.fonts/Changa-Bold.ttf:textfile='$WORKDIR/title.txt':fontcolor=white:fontsize=80:x=(w-text_w)/2:y=(h/2)+50:text_shaping=1:borderw=4:bordercolor=black, \
             drawtext=fontfile=$HOME/.fonts/Changa-Bold.ttf:textfile='$WORKDIR/sub.txt':fontcolor=#c084fc:fontsize=60:x=(w-text_w)/2:y=(h/2)+180:text_shaping=1:borderw=4:bordercolor=black, \
             drawtext=fontfile=$HOME/.fonts/Orbitron-Bold.ttf:text='%{eif\:floor(${REMAINING}-t)/60\:d\:2}\:%{eif\:mod(${REMAINING}-t\,60)\:d\:2}':x=(w-text_w)/2:y=h-250:fontsize=110:fontcolor=#FFD700:box=1:boxcolor=black@0.5:boxborderw=20" \
        -c:v libx264 -preset ultrafast -tune zerolatency -threads 1 -pix_fmt yuv420p -g 60 -r 30 \
        -c:a aac -b:a 128k -ar 44100 -ac 2 \
        -t "$REMAINING" -f flv "$RESTREAM_URL" >/dev/null 2>&1 &
    STANDBY_PID=$!
}

echo "🚀 بدء المراقبة (20 دقيقة)..."
trap 'kill_all; exit 0' INT TERM

# نبدأ بوضع الانتظار فوراً عشان إذا كان طافي يطلع العداد
MODE="STANDBY"
OFFLINE_START=$(date +%s)
start_standby "$MAX_OFFLINE"

while true; do
    NOW=$(date +%s)
    IS_LIVE=$(curl -s -m 5 -A "$UA" "https://kick.com/api/v2/channels/$STREAMER" | grep -o '"is_live":true')

    if [ -n "$IS_LIVE" ]; then
        # الستريمر متصل
        OFFLINE_START=0
        if [ "$MODE" != "LIVE" ]; then
            kill_all
            start_live
            MODE="LIVE"
            echo "🟢 الستريمر متصل! تحويل للبث المباشر..."
        elif ! kill -0 "$LIVE_PID" 2>/dev/null; then
            start_live 
        fi
        sleep 5
    else
        # الستريمر طافي
        if [ "$MODE" = "LIVE" ]; then
            # طفى وهو يبث
            OFFLINE_START=$NOW
            kill_all
            start_standby "$MAX_OFFLINE"
            MODE="STANDBY"
            echo "📴 طفى البث! بدء العداد (20 دقيقة)..."
        elif [ "$MODE" = "STANDBY" ]; then
            ELAPSED=$((NOW - OFFLINE_START))
            REMAINING=$((MAX_OFFLINE - ELAPSED))
            
            if [ "$REMAINING" -le 0 ]; then
                # انتهى الوقت -> قطع الإرسال
                kill_all
                MODE="DEAD"
                echo "🛑 انتهى الوقت (20 دقيقة). تم قطع الإرسال."
            elif ! kill -0 "$STANDBY_PID" 2>/dev/null; then
                start_standby "$REMAINING" 
            fi
        elif [ "$MODE" = "DEAD" ]; then
            sleep 10
        fi
        sleep 10
    fi
done
