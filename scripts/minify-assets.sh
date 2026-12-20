#!/bin/sh
set -eu

export PATH="$PATH:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin"
if ! command -v bunx >/dev/null; then
  echo "error: Install Bun to build the web assets. See README.md." >&2
  exit 1
fi

# Xcode lists the source assets first, in the same order as the bundle outputs.
index=0
while [ "$index" -lt "$SCRIPT_OUTPUT_FILE_COUNT" ]; do
  input=$(printenv "SCRIPT_INPUT_FILE_$index")
  output=$(printenv "SCRIPT_OUTPUT_FILE_$index")

  case "$input" in
    *.html)
      minified=$(bunx --bun html-minifier-terser@7.2.0 --collapse-whitespace \
        --remove-comments --minify-css true --minify-js '{"compress":false,"mangle":false}' "$input")
      ;;
    *.js)
      # Swift joins the plugin scripts inside a function, so runtime.js can return.
      minified=$(bunx --bun terser@5.51.4 --parse bare_returns=true "$input")
      ;;
    *)
      echo "error: Unsupported web asset: $input" >&2
      exit 1
      ;;
  esac

  mkdir -p "$(dirname "$output")"
  printf '%s\n' "$minified" > "$output"
  index=$((index + 1))
done
