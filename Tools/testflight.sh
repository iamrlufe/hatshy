#!/bin/zsh
# Собирает приложение и отправляет его в App Store Connect через аккаунт в Xcode.
# Перед каждой новой отправкой увеличь CURRENT_PROJECT_VERSION: номера сборок не повторяются.
# С аргументом (путь к готовому .xcarchive) сборку пропускает.
# --check путь.xcarchive проверяет файлы без изменений, подписи и отправки.
set -euo pipefail
check_only=0
if [[ ${1:-} == --check ]]; then
  check_only=1
  shift
  (( $# == 1 )) || { print -u2 "Для --check нужен путь к .xcarchive"; exit 2; }
fi
(( $# <= 1 )) || { print -u2 "Ожидался один архив"; exit 2; }
if (( $# == 1 )); then archive=${1:A}; fi
cd "${0:A:h}/.."
if (( ! check_only )); then work=$(mktemp -d); fi
if (( $# == 0 )); then
  archive=$work/Hatshy.xcarchive
  xcodegen generate -q
  xcodebuild archive -quiet -project Diktovka.xcodeproj -scheme Diktovka -destination 'generic/platform=iOS' \
    -archivePath "$archive" -derivedDataPath build-device -allowProvisioningUpdates
fi
app=$archive/Products/Applications/Diktovka.app
[[ -f "$app/Diktovka" && -f "$app/Info.plist" ]] || { print -u2 "В архиве нет приложения Хатшы"; exit 1; }
bundle=$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")
build=$(plutil -extract CFBundleVersion raw -o - "$app/Info.plist")
[[ $bundle == kz.rlufe.diktovka && -n $version && -n $build ]] || { print -u2 "Неверный идентификатор или версия"; exit 1; }
print "Хатшы $version ($build)"
framework=$app/Frameworks/onnxruntime.framework
if [[ -d $framework ]]; then
  # Минимальная версия из бинарного файла. При экспорте Xcode подписывает фреймворк заново.
  minos=$(vtool -show-build "$framework/onnxruntime" | awk '$1 == "minos" && !seen++ {print $2}')
  [[ $minos =~ '^[0-9]+[.][0-9]+([.][0-9]+)?$' ]] || { print -u2 "Не удалось определить minos"; exit 1; }
  current=$(plutil -extract MinimumOSVersion raw -o - "$framework/Info.plist")
  if [[ $current != $minos ]]; then
    print "onnxruntime MinimumOSVersion $current → $minos"
    (( check_only == 0 )) || exit 1
    plutil -replace MinimumOSVersion -string "$minos" "$framework/Info.plist"
  fi
else
  # Статической сборке отдельный фреймворк не требуется.
  linked=$(otool -L "$app/Diktovka")
  [[ $linked != *onnxruntime.framework/* ]] || { print -u2 "В архиве нет динамического onnxruntime"; exit 1; }
fi
if (( check_only )); then exit 0; fi
cat > $work/export.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
P
xcodebuild -exportArchive -archivePath $archive -exportPath $work/export -exportOptionsPlist $work/export.plist -allowProvisioningUpdates
