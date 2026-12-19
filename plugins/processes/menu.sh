#!/bin/sh
# Prints the menu: your 8 busiest processes by CPU, then your 8 largest by memory.
# Only your own processes are listed: quitting someone else's would need an admin password.
me=$(id -u)

# pid, %cpu, memory in KB, start time (5 words), full path (the path is last: it may contain spaces).
list() { ps -U "$me" -x -o pid=,pcpu=,rss=,lstart=,comm= "$1" | head -n 8; }

# Reads list lines; prints one menu line each. $1 = cpu or mem (what the title shows).
lines() {
    while read -r pid cpu rss s1 s2 s3 s4 s5 path; do
        if [ -z "$pid" ] || [ "$pid" = "$$" ]; then continue; fi
        name=${path##*/}
        # Quotes and bars would break the menu line.
        name=$(printf '%s' "$name" | tr '"|' "' ")
        tip=$(printf '%s' "$path" | tr '"|' "' ")
        if [ "$1" = cpu ]; then
            title="$name — $cpu% CPU"
        else
            title="$name — $(awk -v k="$rss" 'BEGIN { if (k >= 1048576) printf "%.1f GB", k / 1048576; else printf "%d MB", k / 1024 }')"
        fi
        # quit.sh gets the start time too: if the number has gone to another program by the click, it refuses.
        printf '%s | run="./quit.sh %s '"'%s'"'" confirm="Quit %s (PID %s)? It gets a polite stop first, then a force-quit after 5 seconds." refresh=true tooltip="%s"\n' \
            "$title" "$pid" "$s1 $s2 $s3 $s4 $s5" "$name" "$pid" "$tip"
    done
}

echo "TOP CPU | disabled=true"
list -r | lines cpu
echo "---"
echo "TOP MEMORY | disabled=true"
list -m | lines mem
