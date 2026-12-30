#!/bin/zsh
# Opens the installed app on its own store with one empty project, for screen recordings and trying
# things out. Your real data is never opened. What you add stays until you start over.
#
# Usage: tools/demo.sh               open the demo, creating the empty project the first time
#        tools/demo.sh --reset       start over with an empty project
#        DEMO_NAME="My App" DEMO_KEY=APP tools/demo.sh --reset   other names for it
set -euo pipefail
app="$HOME/Applications/OpenBoard.app/Contents"
store_dir=/tmp/OpenBoard-demo
store="$store_dir/store.sqlite"

[[ -x "$app/MacOS/OpenBoard" ]] || { echo "Build the app first: ./build.sh"; exit 1; }
if pgrep -f "$app/MacOS/OpenBoard" > /dev/null; then
  echo "OpenBoard is already open. Quit it (⌘Q) first, so your own board stays out of the recording."
  exit 1
fi

[[ "${1:-}" == "--reset" ]] && rm -rf "$store_dir"
if [[ ! -f "$store" ]]; then
  mkdir -p "$store_dir"
  # The command wants a file to be there, and fills an empty one with the current schema.
  touch "$store"
  "$app/Helpers/openboard" --store "$store" projects > /dev/null
  name=${${DEMO_NAME:-Demo}//\'/\'\'}
  key=${${(U)DEMO_KEY:-DEMO}//[^A-Z0-9]/}
  sqlite3 "$store" "
    INSERT INTO project (id, name, sort_order, created_at, key, icon, color, theme_colors)
    VALUES ('demo', '$name', 1, unixepoch() * 1000, '$key', 'sparkles', 'indigo', '#6E5BF0,#C45BD8');
    INSERT INTO lane (id, project_id, name, status, sort_order) VALUES
      ('demo-0', 'demo', 'Backlog', 'backlog', 0), ('demo-1', 'demo', 'To Do', 'todo', 1),
      ('demo-2', 'demo', 'In Progress', 'doing', 2), ('demo-3', 'demo', 'Done', 'done', 3);"
fi

APP_STORE="$store" "$app/MacOS/OpenBoard"
