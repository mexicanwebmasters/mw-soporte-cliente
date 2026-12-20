#!/bin/bash
# Aplica la marca de Mexican Webmasters sobre el código de RustDesk.
# Se corre desde la raíz del repositorio, con el submódulo libs/hbb_common ya descargado:
#   bash mw/aplicar-marca.sh                  (cliente: solo recibe soporte)
#   MW_MODO=tecnico bash mw/aplicar-marca.sh  (técnico: también se conecta a otras PCs)
# Solo usa datos públicos: la IP del servidor y su llave PÚBLICA.
set -euo pipefail

SERVIDOR="${MW_SERVIDOR:-34.3.108.102}"
LLAVE="${MW_LLAVE:-V2v68Jf1P4BFmiAf548T534twhA1Wk+OUuYgzcczPuU=}"
MODO="${MW_MODO:-cliente}"
case "$MODO" in
  cliente)
    NOMBRE_BASE=MWRemoteDesktop
    SOLO_RECIBIR='
        duras.insert("conn-type".to_owned(), "incoming".to_owned());
        duras.insert("disable-installation".to_owned(), "Y".to_owned());' ;;
  tecnico) # se puede instalar como servicio para acceso desatendido, sin límite de equipos
    NOMBRE_BASE=MWRemoteDesktopAdmin
    SOLO_RECIBIR='' ;;
  android) # app del celular de Santiago: solo se conecta a otras PCs (sin compartir la pantalla del
           # celular, así tampoco sale el aviso de estafa de esa pestaña)
    NOMBRE_BASE=MWRemoteDesktopAdmin
    SOLO_RECIBIR='
        duras.insert("conn-type".to_owned(), "outgoing".to_owned());' ;;
  *) echo "MW_MODO debe ser cliente, tecnico o android" >&2; exit 1 ;;
esac
NOMBRE="${MW_NOMBRE:-$NOMBRE_BASE}"

cambiar() { # archivo, texto viejo, texto nuevo (literal, debe existir una vez)
  RUTA="$1" VIEJO="$2" NUEVO="$3" perl -e '
    my ($r, $v, $n) = @ENV{qw(RUTA VIEJO NUEVO)};
    open(my $f, "<:raw", $r) or die "$r: $!"; local $/; my $t = <$f>; close $f;
    # En Windows (CI) los archivos pueden venir con fin de línea CRLF: se aceptan ambos.
    my $patron = join("\r?\n", map { quotemeta } split(/\n/, $v, -1));
    if ($t =~ /\r\n/) { $n =~ s/\r?\n/\r\n/g; }
    my $c = () = $t =~ /$patron/g;
    die "$r: se esperaba 1 coincidencia de [$v] y hay $c\n" if $c != 1;
    $t =~ s/$patron/$n/;
    open($f, ">:raw", $r) or die "$r: $!"; print $f $t; close $f;
    print "ok  $r\n";'
}

# Igual que cambiar, pero con el texto viejo y el nuevo en mw/parches/<nombre>.viejo y .nuevo
# (para bloques largos de código con comillas).
cambiar_f() { # archivo, nombre del parche
  local dir; dir="$(dirname "$0")/parches"
  cambiar "$1" "$(cat "$dir/$2.viejo")" "$(cat "$dir/$2.nuevo")"
}

# 1. Servidor, llave pública y nombre de la app.
cfg=libs/hbb_common/src/config.rs
cambiar "$cfg" 'pub const RENDEZVOUS_SERVERS: &[&str] = &["rs-ny.rustdesk.com"];' \
               "pub const RENDEZVOUS_SERVERS: &[&str] = &[\"$SERVIDOR\"];"
cambiar "$cfg" 'pub const RS_PUB_KEY: &str = "OeVuKk5nlHiXp+APNn0Y3pC1Iwpwn44JGqrQCsWqmBw=";' \
               "pub const RS_PUB_KEY: &str = \"$LLAVE\";"
cambiar "$cfg" 'RwLock::new("RustDesk".to_owned());' "RwLock::new(\"$NOMBRE\".to_owned());"

# 1b. Nombre visible con espacios ("MW Remote Desktop") en ventana, textos y bandeja.
#     El nombre interno (APP_NAME) va sin espacios porque Windows lo usa en carpetas y servicios.
VISIBLE="${MW_VISIBLE:-MW Remote Desktop}"
cambiar src/lang.rs '                let app_name = crate::get_app_name();' \
                    "                let app_name = \"$VISIBLE\".to_owned();"
cambiar flutter/lib/common.dart '  final name = bind.mainGetAppNameSync();' "  final name = '$VISIBLE';"
cambiar flutter/lib/common.dart '    _appName = bind.mainGetAppNameSync();' "    _appName = '$VISIBLE';"
cambiar flutter/lib/mobile/pages/home_page.dart '    return Text(bind.mainGetAppNameSync());' "    return Text('$VISIBLE');"
cambiar src/tray.rs '                "{} {}",
                crate::get_app_name(),' "                \"{} {}\",
                \"$VISIBLE\","
cambiar src/tray.rs '                "{} - {}\n{}",
                crate::get_app_name(),' "                \"{} - {}\\n{}\",
                \"$VISIBLE\","

# 2. Cliente: solo recibir y sin botón de instalar. Los dos: tema oscuro fijo y sin la
#    línea "Powered by". El aviso de copyright y licencia (AGPL) se conserva en "Acerca de".
cambiar src/common.rs 'pub fn load_custom_client() {' 'pub fn load_custom_client() {
    {
        // Sin cuenta ni login: el programa no tiene servidor de cuentas propio y, sin esto,
        // el login apuntaría a admin.rustdesk.com.
        let mut duras = config::HARD_SETTINGS.write().unwrap();
        duras.insert("disable-account".to_owned(), "Y".to_owned());'"$SOLO_RECIBIR"'
        drop(duras);
        config::OVERWRITE_LOCAL_SETTINGS
            .write()
            .unwrap()
            .insert("theme".to_owned(), "dark".to_owned());
        config::DEFAULT_LOCAL_SETTINGS
            .write()
            .unwrap()
            .insert("lang".to_owned(), "es".to_owned());
        config::BUILTIN_SETTINGS
            .write()
            .unwrap()
            .insert("hide-powered-by-me".to_owned(), "Y".to_owned());
    }'

# 2b. El servidor va integrado en el programa, así que no es el público de RustDesk: quita el aviso
#     "please set up your own server" y permite calidad de imagen alta.
cambiar src/common.rs '    crate::get_custom_rendezvous_server(get_option("custom-rendezvous-server")).is_empty()
}' '    false
}'

# 3. Fondo con el diseño del sitio en la ventana principal.
cambiar flutter/lib/desktop/pages/desktop_home_page.dart \
  'color: Theme.of(context).colorScheme.background,' \
  "decoration: const BoxDecoration(
          color: Color(0xFF0B0C0F),
          image: DecorationImage(
              image: AssetImage('assets/mw_fondo.png'), fit: BoxFit.cover),
        ),"

# 3. (cont.) Tarjetas de aviso (como "Instalar") con degradado verde de la marca en vez del rosa.
cambiar "flutter/lib/desktop/pages/desktop_home_page.dart" '                  Color.fromARGB(255, 226, 66, 188),
                  Color.fromARGB(255, 244, 114, 124),' '                  Color.fromARGB(255, 20, 83, 45),
                  Color.fromARGB(255, 37, 211, 102),'

# 3. (cont.) Color de acento de toda la app (botones, selección, enlaces) en verde de la marca.
#    En botones con texto blanco se usa un verde un poco más oscuro para que se lea bien.
tema=flutter/lib/common.dart
cambiar "$tema" '  static const Color accent = Color(0xFF0071FF);
  static const Color accent50 = Color(0x770071FF);
  static const Color accent80 = Color(0xAA0071FF);' '  static const Color accent = Color(0xFF16A34A);
  static const Color accent50 = Color(0x7716A34A);
  static const Color accent80 = Color(0xAA16A34A);'
cambiar "$tema" '  static const Color idColor = Color(0xFF00B6F0);' '  static const Color idColor = Color(0xFF25D366);'
cambiar "$tema" '  static const Color button = Color(0xFF2C8CFF);' '  static const Color button = Color(0xFF16A34A);'
cambiar "$tema" '    colorScheme: ColorScheme.dark(
      primary: Colors.blue,' '    colorScheme: ColorScheme.dark(
      primary: MyTheme.accent,'

# 3a. Textos propios, bilingües. La app abre en español (ver paso 2) y se puede cambiar a
#     inglés en Ajustes > Idioma; los demás idiomas usan el texto en inglés.
inicio=flutter/lib/desktop/pages/desktop_home_page.dart
#     Título en una sola línea (se ajusta al ancho) y botón "EN"/"ES" en la esquina, frente al logo.
cambiar_f "$inicio" titulo
cambiar_f "$inicio" logo
cambiar "$inicio" 'translate("desk_tip"),' 'translate("mw_desk_tip"),'
cambiar src/lang/es.rs '        ("Your Desktop", "Tu escritorio"),' '        ("mw_titulo", "Acceso Remoto Seguro"),
        ("mw_desk_tip", "Nuestro equipo de soporte podrá conectarse a tu equipo con este ID y la contraseña de un solo uso."),
        ("mw_aviso", "Distribuido por Mexican Webmaster LLC.\nCódigo fuente: github.com/mexicanwebmasters/mw-soporte-cliente"),
        ("Your Desktop", "Tu escritorio"),'
cambiar src/lang/en.rs '        ("desk_tip", "Your desktop can be accessed with this ID and password."),' '        ("mw_titulo", "Secure Remote Access"),
        ("mw_desk_tip", "Our support team will be able to connect to your computer with this ID and the one-time password."),
        ("mw_aviso", "Distributed by Mexican Webmaster LLC.\nSource code: github.com/mexicanwebmasters/mw-soporte-cliente"),
        ("desk_tip", "Your desktop can be accessed with this ID and password."),'

# 3a-bis. Ajustes > Idioma: solo Español e Inglés (sin "Predeterminado" ni los demás idiomas).
ajustes=flutter/lib/desktop/pages/desktop_setting_page.dart
cambiar "$ajustes" "      List<dynamic> langsList = jsonDecode(data['langs']!);" \
"      List<dynamic> langsList = jsonDecode(data['langs']!)
          .where((v) => v[0] == 'es' || v[0] == 'en')
          .toList();"
cambiar "$ajustes" "      keys.insert(0, defaultOptionLang);
      values.insert(0, translate('Default'));" ""
cambiar "$ajustes" "        currentKey = defaultOptionLang;" "        currentKey = 'es';"

# 3b. "Acerca de": enlaces a nuestro sitio, colores de la marca y aviso de distribución.
#     Se conservan el copyright de RustDesk y el texto de la licencia (lo pide la AGPL).
acerca=flutter/lib/desktop/pages/desktop_setting_page.dart
cambiar "$acerca" "launchUrlString('https://rustdesk.com/privacy.html');" \
                  "launchUrlString('https://mexicanwebmasters.com/politica-de-privacidad/');"
cambiar "$acerca" "launchUrlString('https://rustdesk.com');" \
                  "launchUrlString('https://mexicanwebmasters.com');"
cambiar "$acerca" 'decoration: const BoxDecoration(color: Color(0xFF2c8cff)),' \
                  'decoration: const BoxDecoration(color: Color(0xFF14532D)),'
#     Primero "Distribuido por…" y abajo, discreto y en verde, el copyright de RustDesk.
cambiar_f "$acerca" acerca

# 3c. Aviso de instalar (técnico) corto y claro.
cambiar src/lang/es.rs '        ("install_tip", "Debido al Control de cuentas de usuario, es posible que RustDesk no funcione correctamente como escritorio remoto. Para evitar este problema, haga clic en el botón de abajo para instalar RustDesk a nivel de sistema."),' \
  '        ("install_tip", "Instala RustDesk en esta PC para mejor rendimiento y acceso sin interrupciones."),'
cambiar src/lang/en.rs '        ("install_tip", "Due to UAC, RustDesk can not work properly as the remote side in some cases. To avoid UAC, please click the button below to install RustDesk to the system."),' \
  '        ("install_tip", "Install RustDesk on this PC for better performance and uninterrupted access."),'

# 4. Logo, ícono y fondo.
cp mw/assets/logo.png      flutter/assets/logo.png
cp mw/assets/icon.png      flutter/assets/icon.png
cp mw/assets/mw_fondo.png  flutter/assets/mw_fondo.png
cp mw/assets/app_icon.ico  flutter/windows/runner/resources/app_icon.ico
cp mw/assets/app_icon.ico  res/icon.ico
cp mw/assets/tray-icon.ico res/tray-icon.ico
cp mw/assets/icon.png      res/icon.png
# Admin (técnico): ícono propio del Centro de Operaciones en el .exe, el instalador y los accesos.
if [ "$MODO" = tecnico ] && [ -f mw/assets/admin_icon.ico ]; then
  cp mw/assets/admin_icon.ico flutter/windows/runner/resources/app_icon.ico
  cp mw/assets/admin_icon.ico res/icon.ico
fi

# 4b. Mac: el paquete se llama como APP_NAME (el código busca /Applications/<APP_NAME>.app),
#     con nombre visible, identificador propio e ícono de la marca.
mac=flutter/macos/Runner
if [ "$MODO" = cliente ]; then ID_MAC=com.mexicanwebmasters.remotedesktop; else ID_MAC=com.mexicanwebmasters.remotedesktop.admin; fi
cambiar $mac/Configs/AppInfo.xcconfig 'PRODUCT_NAME = RustDesk' "PRODUCT_NAME = $NOMBRE"
cambiar $mac/Configs/AppInfo.xcconfig 'PRODUCT_BUNDLE_IDENTIFIER = com.carriez.flutterHbb' "PRODUCT_BUNDLE_IDENTIFIER = $ID_MAC"
cambiar $mac/Info.plist '	<key>CFBundleName</key>
	<string>$(PRODUCT_NAME)</string>' "	<key>CFBundleName</key>
	<string>$VISIBLE</string>
	<key>CFBundleDisplayName</key>
	<string>$VISIBLE</string>"
cambiar $mac/Info.plist '			<string>com.carriez.rustdesk</string>' "			<string>$ID_MAC</string>"
cambiar $mac/Info.plist '				<string>rustdesk</string>' "				<string>$(echo "$NOMBRE" | tr 'A-Z' 'a-z')</string>"
cambiar build.py "system2('cp -rf ../target/release/service ./build/macos/Build/Products/Release/RustDesk.app/Contents/MacOS/')" \
  "system2('cp -rf ../target/release/service ./build/macos/Build/Products/Release/$NOMBRE.app/Contents/MacOS/')"
if command -v iconutil >/dev/null; then # solo existe en Mac
  set_ico=$(mktemp -d)/AppIcon.iconset; mkdir -p "$set_ico"
  ICONO_MAC=mw/assets/mac_icon_1024.png
  if [ "$MODO" = tecnico ] && [ -f mw/assets/admin_mac_icon_1024.png ]; then ICONO_MAC=mw/assets/admin_mac_icon_1024.png; fi
  for t in 16 32 128 256 512; do
    sips -z $t $t "$ICONO_MAC" --out "$set_ico/icon_${t}x${t}.png" >/dev/null
    sips -z $((t*2)) $((t*2)) "$ICONO_MAC" --out "$set_ico/icon_${t}x${t}@2x.png" >/dev/null
  done
  iconutil -c icns "$set_ico" -o $mac/AppIcon.icns && echo "ok  $mac/AppIcon.icns"
fi

# 5. Android: nombre, íconos e identificador propio (así no choca con la app oficial de RustDesk).
and=flutter/android/app
cambiar $and/src/main/AndroidManifest.xml 'android:label="RustDesk"' "android:label=\"$VISIBLE\""
cambiar $and/src/main/AndroidManifest.xml 'android:label="RustDesk Input"' "android:label=\"$VISIBLE Input\""
cambiar $and/src/main/res/values/strings.xml '<string name="app_name">RustDesk</string>' "<string name=\"app_name\">$VISIBLE</string>"
cambiar $and/src/main/res/values/strings.xml 'when RustDesk screen sharing' "when $VISIBLE screen sharing"
k=$and/src/main/kotlin/com/carriez/flutter_hbb
cambiar $k/MainService.kt 'const val DEFAULT_NOTIFY_TITLE = "RustDesk"' "const val DEFAULT_NOTIFY_TITLE = \"$VISIBLE\""
cambiar $k/MainService.kt 'val channelName = "RustDesk Service"' "val channelName = \"$VISIBLE\""
if [ "$MODO" = cliente ]; then ID_ANDROID=com.mexicanwebmasters.soporte; else ID_ANDROID=com.mexicanwebmasters.remotedesktop; fi
cambiar $and/build.gradle 'applicationId "com.carriez.flutter_hbb"' "applicationId \"$ID_ANDROID\""
if [ "$MODO" = android ]; then FONDO_ICONO='#000000'; else FONDO_ICONO='#0B0C0F'; fi
cambiar $and/src/main/res/values/ic_launcher_background.xml '#ffffff' "$FONDO_ICONO"
cp -r mw/assets/android/. $and/src/main/res/
# Admin del celular: ícono del Centro de Operaciones (cabe completo en el círculo del celular).
if [ "$MODO" = android ] && [ -d mw/assets/admin_android ]; then cp -r mw/assets/admin_android/. $and/src/main/res/; fi
# "Acerca de" en el celular: nuestro sitio y nuestra política de privacidad (Google Play revisa que coincidan).
m=flutter/lib/mobile/pages
cambiar $m/settings_page.dart $'
const url = \x27https://rustdesk.com/\x27;' $'
const url = \x27https://mexicanwebmasters.com/soporte-remoto/\x27;'
cambiar $m/settings_page.dart "                  child: Text('rustdesk.com'," "                  child: Text('mexicanwebmasters.com',"
cambiar $m/settings_page.dart "launchUrlString('https://rustdesk.com/privacy.html')" "launchUrlString('https://mexicanwebmasters.com/politica-de-privacidad/#app-mw-remote-desktop')"
if [ "$MODO" = cliente ]; then
  # App de clientes: sin el aviso rosa de estafa (solo se conecta a nuestro servidor privado) y sin el
  # menú de contraseñas (siempre contraseña de un solo uso; el cliente no cambia nada).
  cambiar $m/server_page.dart '                  if (gFFI.userModel.userName.value.isEmpty &&
                      bind.mainGetLocalOption(key: "show-scam-warning") !=
                          "N") {' '                  if (false) {'
  cambiar $m/server_page.dart '                !serverModel.mediaOk &&
                        gFFI.userModel.userName.value.isEmpty &&
                        bind.mainGetLocalOption(key: "show-scam-warning") != "N"' '                false'
  cambiar $m/server_page.dart '      ? [_DropDownAction()]' '      ? <Widget>[]'
  # Al abrir la app el servicio arranca solo: el cliente solo acepta el aviso de Android para compartir la pantalla.
  cambiar $m/server_page.dart '    gFFI.serverModel.checkAndroidPermission();
  }' '    gFFI.serverModel.checkAndroidPermission();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!gFFI.serverModel.isStart) {
        await gFFI.serverModel.checkRequestNotificationPermission();
        await gFFI.serverModel.startService();
      }
    });
  }'
  # Encabezado como en la PC (logo, título y explicación); permisos en una sección desplegable cerrada (la
  # sesión empieza solo viendo la pantalla; el cliente activa el control cuando quiera). Abajo solo "Distribuido por Mexican Webmaster LLC."; el código fuente va en la ficha de Play.
  cambiar $m/server_page.dart '                        buildPresetPasswordWarningMobile(),' '                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Image.asset("assets/logo_movil.png",
                                      height: 54),
                                  const SizedBox(width: 14),
                                  const Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text("Mexican",
                                            style: TextStyle(
                                                fontSize: 26,
                                                height: 1.1,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.white)),
                                        Text("Webmasters",
                                            style: TextStyle(
                                                fontSize: 26,
                                                height: 1.1,
                                                fontWeight: FontWeight.bold,
                                                color: Color(0xFF25D366))),
                                      ]),
                                ]),
                                const SizedBox(height: 16),
                                Text(translate("mw_titulo"),
                                    style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                Text(translate("mw_desk_tip"),
                                    style: const TextStyle(
                                        fontSize: 14,
                                        color: Colors.white70)),
                              ]),
                        ),
                        buildPresetPasswordWarningMobile(),'
  cambiar $m/server_page.dart '                        const PermissionChecker(),' '                        Theme(
                          data: Theme.of(context)
                              .copyWith(dividerColor: Colors.transparent),
                          child: ExpansionTile(
                            leading: const Icon(Icons.tune, color: Color(0xFF25D366)),
                            iconColor: const Color(0xFF25D366),
                            collapsedIconColor: const Color(0xFF25D366),
                            title: Text(translate("Permissions")),
                            children: const [PermissionChecker()],
                          ),
                        ),'
  cambiar $m/server_page.dart '                        SizedBox.fromSize(size: const Size(0, 15.0)),' '                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(translate("mw_aviso").split("\n").first,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white54)),
                        ),'
  # Solo ver y controlar (con permiso del cliente): sin audio, cámara, archivos ni portapapeles.
  man=$and/src/main/AndroidManifest.xml
  cambiar $man '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE" />' '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE" tools:node="remove" />'
  cambiar $man '    <uses-permission android:name="android.permission.RECORD_AUDIO" />' '    <uses-permission android:name="android.permission.RECORD_AUDIO" tools:node="remove" />
    <uses-permission android:name="android.permission.CAMERA" tools:node="remove" />
    <uses-permission android:name="android.permission.BLUETOOTH" tools:node="remove" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" tools:node="remove" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" tools:node="remove" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" tools:node="remove" />
    <uses-permission android:name="android.permission.NEARBY_WIFI_DEVICES" tools:node="remove" />'
  cambiar $man 'android:foregroundServiceType="specialUse|mediaProjection|microphone"' 'android:foregroundServiceType="specialUse|mediaProjection"'
  cambiar $m/server_page.dart '      if (!gFFI.serverModel.isStart) {
        await gFFI.serverModel.checkRequestNotificationPermission();' '      for (final k in [
        kOptionEnableFileTransfer,
        kOptionEnableAudio,
        kOptionEnableClipboard
      ]) {
        await bind.mainSetOption(key: k, value: "N");
      }
      if (!gFFI.serverModel.isStart) {
        await gFFI.serverModel.checkRequestNotificationPermission();'
  # En Permisos solo quedan Captura de pantalla y Control de entrada.
  cambiar $m/server_page.dart '          PermissionRow(
            translate("Transfer file"),' '          if (false) PermissionRow(
            translate("Transfer file"),'
  cambiar $m/server_page.dart '          if (isAndroid &&
              !bind.isDisableSettings() &&
              !bind.isOutgoingOnly() &&' '          if (false &&
              isAndroid &&
              !bind.isDisableSettings() &&
              !bind.isOutgoingOnly() &&'
  cambiar $m/server_page.dart '          hasAudioPermission
              ? PermissionRow(translate("Audio Capture")' '          if (false) hasAudioPermission
              ? PermissionRow(translate("Audio Capture")'
  cambiar $m/server_page.dart '          PermissionRow(
            translate("Enable clipboard"),' '          if (false) PermissionRow(
            translate("Enable clipboard"),'
  # Aviso para activar el control: textos cortos y claros.
  cambiar src/lang/es.rs '        ("Open System Setting", "Configuración del sistema abierto"),' '        ("Open System Setting", "Abrir configuración"),'
  cambiar src/lang/es.rs '        ("How to get Android input permission?", "¿Cómo obtener el permiso de entrada de Android?"),' '        ("How to get Android input permission?", "Permitir el control"),'
  cambiar src/lang/es.rs '        ("android_input_permission_tip1", "Para que un dispositivo remoto controle su dispositivo Android a través del ratón o toque, debe permitir que RustDesk use el servicio de \"Accesibilidad\"."),' '        ("android_input_permission_tip1", "Para que nuestro técnico pueda tocar y escribir en tu celular, actívalo una sola vez. Puedes apagarlo cuando quieras."),'
  cambiar src/lang/es.rs '        ("android_input_permission_tip2", "Vaya a la página de configuración del sistema que se abrirá a continuación, busque y acceda a [Servicios instalados], active el servicio [RustDesk Input]."),' '        ("android_input_permission_tip2", "Toca \"Abrir configuración\", entra a [Aplicaciones instaladas], toca [RustDesk Input] y actívalo."),'
  cambiar src/lang/en.rs '        ("Open System Setting", "Open system setting"),' '        ("Open System Setting", "Open settings"),'
  cambiar src/lang/en.rs '        ("android_input_permission_tip1", "In order for a remote device to control your Android device via mouse or touch, you need to allow RustDesk to use the \"Accessibility\" service."),' '        ("android_input_permission_tip1", "So our technician can tap and type on your phone, turn this on once. You can turn it off anytime."),'
  cambiar src/lang/en.rs '        ("android_input_permission_tip2", "Please go to the next system settings page, find and enter [Installed Services], turn on [RustDesk Input] service."),' '        ("android_input_permission_tip2", "Tap \"Open settings\", go to [Installed apps], tap [RustDesk Input] and turn it on."),'
  # Verde de la marca como en la PC: tarjetas oscuras semitransparentes sobre el fondo, íconos del ID y contraseña, "Listo" y Permisos.
  cambiar $m/server_page.dart '          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),' '          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          color: const Color(0x99000000),
          elevation: 0,'
  cambiar $m/server_page.dart '    const Color colorPositive = Colors.green;' '    const Color colorPositive = Color(0xFF25D366);'
  cambiar $m/server_page.dart '              const Icon(Icons.perm_identity,
                      color: Colors.grey, size: iconSize)' '              const Icon(Icons.perm_identity,
                      color: Color(0xFF25D366), size: iconSize)'
  cambiar $m/server_page.dart '              const Icon(Icons.lock_outline, color: Colors.grey, size: iconSize)' '              const Icon(Icons.lock_outline, color: Color(0xFF25D366), size: iconSize)'
  cp mw/assets/logo_movil.png flutter/assets/logo_movil.png
  # Fondo verde de la marca en toda la pantalla (la misma imagen de la PC).
  cambiar $m/server_page.dart '            builder: (context, serverModel, child) => SingleChildScrollView(' '            builder: (context, serverModel, child) => Container(
                constraints: const BoxConstraints.expand(),
                decoration: const BoxDecoration(
                    image: DecorationImage(
                        image: AssetImage("assets/mw_fondo.png"),
                        fit: BoxFit.cover)),
                child: SingleChildScrollView('
  cambiar $m/server_page.dart '                )));
  }
}

void checkService()' '                ))));
  }
}

void checkService()'
  # Una sola pantalla: Compartir pantalla (sin Chat ni Ajustes) y sin barra de pestañas.
  h=flutter/lib/mobile/pages/home_page.dart
  cambiar $h '      _chatPageTabIndex = _pages.length;
      _pages.addAll([ChatPage(type: ChatPageType.mobileMain), ServerPage()]);' '      _pages.add(ServerPage());'
  cambiar $h '    _pages.add(SettingsPage());' ''
  cambiar $h '          bottomNavigationBar: BottomNavigationBar(' '          bottomNavigationBar: _pages.length < 2 ? null : BottomNavigationBar('
fi

echo "Marca aplicada ($MODO): $NOMBRE -> $SERVIDOR"
