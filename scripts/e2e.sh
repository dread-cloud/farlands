#!/bin/bash
# scripts/e2e.sh <server folder>: the first milestone, for real. Starts the Paper server in that folder
# (a flat, peaceful TEST world with paper.jar, an accepted eula.txt and online-mode=false; never a real
# server, players get killed), has ten Roblox players play while a Java player watches, and checks both.
# Needs Java 25 and lune (https://github.com/lune-org/lune) on the PATH.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
server=$(cd "$1" && pwd) || exit 1
out=$(mktemp -d)
cd "$repo" && ./gradlew -q :plugin:jar || exit 1
watcher=$(./gradlew -q :plugin:testClasspath | tail -1)
mkdir -p "$server/plugins" && cp dist/Farlands-*.jar "$server/plugins/Farlands.jar"
port=$(sed -n 's/^server-port=//p' "$server/server.properties")

mkfifo "$out/console"
(cd "$server" && exec java -Xmx2G -jar paper.jar --nogui) < "$out/console" > "$out/server.log" 2>&1 &
paper=$!
exec 3> "$out/console"
trap 'kill ${watch:-} 2>/dev/null; echo stop >&3; wait $paper 2>/dev/null; rm -rf "$out"' EXIT
for _ in $(seq 1 120); do
    grep -qE 'Ready for Roblox|Farlands couldn' "$out/server.log" && break
    kill -0 $paper 2>/dev/null || break
    sleep 1
done
grep -q 'Ready for Roblox' "$out/server.log" || { echo "The server didn't start:"; tail -20 "$out/server.log"; exit 1; }
setting() { sed -n "s/^$1: *//p" "$server/plugins/Farlands/config.yml" | tr -d "\"'"; }

web=$(setting port)
java -cp "$watcher" dev.farlands.plugin.JavaWatcher "$port" 130 > "$out/watcher.log" 2>&1 &
watch=$!
sleep 3
# Ten Roblox servers with a player each (the last has two), at the same time
play() {
    FARLANDS_PART=$1 timeout 100 lune run roblox/tests/play "http://127.0.0.1:${web:-8790}" "$(setting secret)" $((700000000 + $1)) 2>&1 | while IFS= read -r line; do
        case $line in "CONSOLE "*) echo "${line#CONSOLE }" >&3 ;; *) echo "$line" ;; esac
    done > "$out/play$1.log"
}
play 1 &
first=$!
play 3 &
third=$!
play 4 &
fourth=$!
play 5 &
fifth=$!
play 6 &
sixth=$!
play 7 &
seventh=$!
play 8 &
eighth=$!
play 9 &
ninth=$!
play 10 &
tenth=$!
play 2
wait $first $third $fourth $fifth $sixth $seventh $eighth $ninth $tenth
cat "$out/play1.log" "$out/play2.log" "$out/play3.log" "$out/play4.log" "$out/play5.log" "$out/play6.log" "$out/play7.log" "$out/play8.log" "$out/play9.log" "$out/play10.log" | tee "$out/play.log"

failed=0
check() { if grep -qE "$2" "$out/$3"; then echo "ok $1"; else echo "FAILED: $1"; failed=1; fi; }
check "the first half played through" '^DONE 1' play.log
check "and the second" '^DONE 2' play.log
check "and the riding" '^RIDDEN 3' play.log
check "both halves" '^RIDDEN 4' play.log
check "and the gliding" '^GLIDED' play.log
check "every way to move" '^MOVED' play.log
check "signs, books and maps" '^WROTE' play.log
check "boss bars, scoreboards, lists and health" '^SHOWN' play.log
check "swords, bows, shields and spears" '^FOUGHT' play.log
check "particles, fireworks, pistons and lids" '^SEEN' play.log
final=$(sed -n 's/^FINAL //p' "$out/play.log")
check "the Java player saw them join" 'sees \+RobloxTester1( |$)' watcher.log
spot() { sed -n "s/^$1 //p" "$out/play.log" | sed 's/[()]/\\&/g'; }
check "the Java player saw that block break" "block $(spot BREAKS) is now 0$" watcher.log
check "the Java player saw the stone placed" "block $(spot PLACES) is now 1$" watcher.log
check "both agree where they ended up ($final)" "player at $(printf '%.2f %.2f %.2f' ${final:-9 9 9})" watcher.log
check "the Java player reads a phrase from Roblox" 'chat .*RobloxTester2.*Follow me' watcher.log
check "but not a command that talks" 'BLOCKED' play.log
if grep -q '^BRIDGED' "$out/play.log"; then
    check "and what's typed in Roblox's chat" 'chat .*RobloxTester2.*shall we build a castle' watcher.log
    check "once, also if it's a phrase" 'chat .*RobloxTester2.*Thanks!' watcher.log
fi
if grep -q 'secret message' "$out/watcher.log"; then echo "FAILED: something from Roblox that shouldn't reach Minecraft did"; failed=1; fi
# The boat that jumps 25 blocks is the test cheating
if grep -E 'RobloxTester.*(moved (wrongly|too quickly))' "$out/server.log" | grep -v 'Oak Boat .*RobloxTester3.* moved too quickly! .*,25\.0'; then echo "FAILED: the server didn't like how they moved"; failed=1; fi
exit $failed
