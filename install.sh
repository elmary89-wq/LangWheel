#!/bin/bash
# Установка LangWheel: собирает программу, ставит запуск при входе в систему,
# выключает системное «Предыдущий источник ввода» (Ctrl+Пробел) и системное действие
# глобуса, чтобы не было двойного переключения.
#   bash install.sh             — установить
#   bash install.sh --uninstall — удалить и вернуть системные настройки
# Нужны Command Line Tools (xcode-select --install) — в них есть swiftc.
set -e
DIR="$HOME/Library/Application Support/LangWheel"
LABEL=com.langwheel.agent
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SRC="$(cd "$(dirname "$0")" && pwd)/LangWheel.swift"
UIDN=$(id -u)
HK60_PARAMS='<key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>262144</integer></array><key>type</key><string>standard</string></dict>'
HK60_OFF="<dict><key>enabled</key><false/>$HK60_PARAMS</dict>"
HK60_ON="<dict><key>enabled</key><true/>$HK60_PARAMS</dict>"

if [ "$1" = "--uninstall" ]; then
  launchctl bootout "gui/$UIDN/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  PREV=$(cat "$DIR/prev_fn" 2>/dev/null || echo unset)
  if [ "$PREV" = "unset" ]; then
    defaults delete com.apple.HIToolbox AppleFnUsageType 2>/dev/null || true
  else
    defaults write com.apple.HIToolbox AppleFnUsageType -int "$PREV"
  fi
  PREVH=$(cat "$DIR/prev_fn_host" 2>/dev/null || echo unset)
  if [ "$PREVH" = "unset" ]; then
    defaults -currentHost delete com.apple.HIToolbox AppleFnUsageType 2>/dev/null || true
  else
    defaults -currentHost write com.apple.HIToolbox AppleFnUsageType -int "$PREVH"
  fi
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 60 "$HK60_ON"
  rm -rf "$DIR"
  killall cfprefsd 2>/dev/null || true
  echo "LangWheel удалён, системные настройки возвращены."
  exit 0
fi

[ -f "$SRC" ] || { echo "Не найден $SRC"; exit 1; }
command -v swiftc >/dev/null || { echo "Нет swiftc. Поставь: xcode-select --install"; exit 1; }

mkdir -p "$DIR"
# прежнее значение действия глобуса — запоминаем один раз, для отката
[ -f "$DIR/prev_fn" ] || { defaults read com.apple.HIToolbox AppleFnUsageType 2>/dev/null || echo unset; } > "$DIR/prev_fn"

[ -f "$DIR/prev_fn_host" ] || { defaults -currentHost read com.apple.HIToolbox AppleFnUsageType 2>/dev/null || echo unset; } > "$DIR/prev_fn_host"

echo "Собираю программу (около минуты)..."
swiftc -O -o "$DIR/LangWheel" "$SRC"

cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>$DIR/LangWheel</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ThrottleInterval</key><integer>10</integer>
<key>StandardErrorPath</key><string>$DIR/langwheel.log</string>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
PL

defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 60 "$HK60_OFF"
defaults write com.apple.HIToolbox AppleFnUsageType -int 0
defaults -currentHost write com.apple.HIToolbox AppleFnUsageType -int 0   # на части маков действует только эта копия
killall cfprefsd 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true   # значок раскладки в углу перечитает настройки
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true

launchctl bootout "gui/$UIDN/$LABEL" 2>/dev/null || true
sleep 3   # bootout асинхронный: без паузы bootstrap падает с «Input/output error»
launchctl bootstrap "gui/$UIDN" "$PLIST" 2>/dev/null \
  || { sleep 3; launchctl bootstrap "gui/$UIDN" "$PLIST" 2>/dev/null; } \
  || launchctl load -w "$PLIST"
sleep 2
if pgrep -x LangWheel >/dev/null; then echo "Программа запущена."; else echo "ВНИМАНИЕ: программа не запустилась, смотри $DIR/langwheel.log"; fi
echo
echo "Готово. Если macOS спросит про «Мониторинг ввода» — нажми «Разрешить»"
echo "(Системные настройки → Конфиденциальность и безопасность → Мониторинг ввода → LangWheel)."
echo "Если после выдачи разрешения глобус молчит — запусти снова: bash install.sh"
echo "Если плашка показывает один язык, а значок в углу экрана другой — выйди из учётной записи и войди снова"
echo "(так macOS применяет отключение системного действия глобуса), потом нажми глобус ещё раз."
echo "Проверка: нажми глобус несколько раз — раскладки пойдут по кругу."
