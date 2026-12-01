#!/bin/bash
# Обновляет план: plan.json → сайт (index.html) и редактор (editor.html), коммит и пуш.
#
# Откуда берётся план (по порядку):
#   1) файл, переданный аргументом:        ./update-site.command bd-plan.json
#   2) самый свежий ~/Downloads/bd-plan*.json, если он новее plan.json
#      (его сохраняет кнопка «Сохранить для сайта» в editor.html)
#   3) буфер обмена (кнопка «Скопировать для сайта» на странице в claude.ai)
#   4) иначе просто пересобирает сайт и редактор из текущего plan.json

cd "$(dirname "$0")" || exit 1

finish() {
  echo
  if [ -t 0 ]; then read -r -p "Нажми Enter, чтобы закрыть окно…" _; fi
  exit "$1"
}

SITE_TPL="site-template.html"
EDIT_TPL="editor-template.html"
PLAN="plan.json"
TMP_JSON="$(mktemp "${TMPDIR:-/tmp}/bdplan.XXXXXX")"
trap 'rm -f "$TMP_JSON" "$TMP_JSON.out"' EXIT

for f in "$SITE_TPL" "$EDIT_TPL"; do
  [ -f "$f" ] || { echo "✗ Не найден $f рядом со скриптом."; finish 1; }
done

is_plan() { head -c 400 "$1" | grep -q '"tasks"\|"exportedAt"' && grep -q '"tasks"' "$1"; }

SRC=""
if [ -n "$1" ]; then
  cp "$1" "$TMP_JSON" || finish 1; SRC="файл $1"
else
  DL="$(ls -t "$HOME"/Downloads/bd-plan*.json 2>/dev/null | head -1)"
  if [ -n "$DL" ] && { [ ! -f "$PLAN" ] || [ "$DL" -nt "$PLAN" ]; }; then
    cp "$DL" "$TMP_JSON"; SRC="«Загрузки»: $(basename "$DL")"
  elif command -v pbpaste >/dev/null 2>&1 && pbpaste > "$TMP_JSON" 2>/dev/null && is_plan "$TMP_JSON" \
       && ! cmp -s "$TMP_JSON" "$PLAN"; then
    SRC="буфер обмена"
  elif [ -f "$PLAN" ]; then
    cp "$PLAN" "$TMP_JSON"; SRC="текущий plan.json (новых правок не найдено)"
  else
    echo "✗ Нет данных плана: ни plan.json, ни bd-plan.json в «Загрузках», ни плана в буфере."
    finish 1
  fi
fi

if ! is_plan "$TMP_JSON"; then
  echo "✗ В источнике ($SRC) нет плана."
  echo "  В editor.html нажми «Сохранить для сайта» и запусти скрипт ещё раз."
  finish 1
fi
echo "• Источник: $SRC"

[ "$TMP_JSON" -ef "$PLAN" ] || cp "$TMP_JSON" "$PLAN"

ISO_DATE="$(grep -o '"exportedAt": *"[0-9-]*"' "$PLAN" | head -1 | grep -o '[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}')"
if [ -n "$ISO_DATE" ]; then
  PLAN_DATE="$(echo "$ISO_DATE" | awk -F- '{print $3"."$2"."$1}')"
else
  PLAN_DATE="$(date +%d.%m.%Y)"
fi
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

build() { # template out
  perl -e '
    local $/;
    open my $t, "<:raw", $ARGV[0] or die "template: $!"; my $tpl = <$t>;
    open my $j, "<:raw", $ARGV[1] or die "json: $!";     my $js  = <$j>;
    $js =~ s/\s+\z//;
    $js =~ s{</}{<\\/}g;
    my $ph = "/*SNAPSHOT*/null";
    my $i = index($tpl, $ph); die "no snapshot placeholder\n" if $i < 0;
    substr($tpl, $i, length $ph) = $js;
    for my $pair (["__PLAN_DATE__", $ARGV[2]], ["__BUILT_AT__", $ARGV[3]]) {
      my ($k, $v) = @$pair;
      while ((my $p = index($tpl, $k)) >= 0) { substr($tpl, $p, length $k) = $v; }
    }
    open my $o, ">:raw", $ARGV[4] or die "out: $!"; print $o $tpl;
  ' "$1" "$PLAN" "$PLAN_DATE" "$BUILT_AT" "$TMP_JSON.out" && mv "$TMP_JSON.out" "$2"
}

build "$SITE_TPL" index.html  || { echo "✗ Не удалось собрать index.html"; finish 1; }
build "$EDIT_TPL" editor.html || { echo "✗ Не удалось собрать editor.html"; finish 1; }
TASKS="$(grep -o '"track":' "$PLAN" | wc -l | tr -d ' ')"
echo "✓ Собраны index.html и editor.html: план от $PLAN_DATE, блоков: $TASKS"

# --- коммит и пуш ---
if ! git --version >/dev/null 2>&1; then
  echo "• git в терминале не найден. Закоммить и запушь в GitHub Desktop: Commit to main → Push origin."
  finish 0
fi

git add "$PLAN" index.html editor.html
if git diff --cached --quiet; then
  echo "• Изменений нет, сайт уже актуален."
  finish 0
fi
git commit -q -m "План от $PLAN_DATE" && echo "✓ Коммит: План от $PLAN_DATE"

if git remote get-url origin >/dev/null 2>&1; then
  if git push -q origin HEAD; then
    echo "✓ Запушено. Сайт обновится через 1–2 минуты."
  else
    echo "✗ Push не прошёл. Запушь в GitHub Desktop: Push origin."
    finish 1
  fi
else
  echo "• У репозитория нет remote. Опубликуй его в GitHub Desktop (Publish repository)."
fi
finish 0
