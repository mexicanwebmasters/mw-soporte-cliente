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
    NOMBRE_BASE=MexicanWebmasters
    SOLO_RECIBIR='
        let mut duras = config::HARD_SETTINGS.write().unwrap();
        duras.insert("conn-type".to_owned(), "incoming".to_owned());
        duras.insert("disable-installation".to_owned(), "Y".to_owned());' ;;
  tecnico) # se puede instalar como servicio para acceso desatendido, sin límite de equipos
    NOMBRE_BASE=MWTecnico
    SOLO_RECIBIR='' ;;
  *) echo "MW_MODO debe ser cliente o tecnico" >&2; exit 1 ;;
esac
NOMBRE="${MW_NOMBRE:-$NOMBRE_BASE}"

cambiar() { # archivo, texto viejo, texto nuevo (literal, debe existir una vez)
  RUTA="$1" VIEJO="$2" NUEVO="$3" perl -e '
    my ($r, $v, $n) = @ENV{qw(RUTA VIEJO NUEVO)};
    open(my $f, "<:raw", $r) or die "$r: $!"; local $/; my $t = <$f>; close $f;
    my $c = () = $t =~ /\Q$v\E/g;
    die "$r: se esperaba 1 coincidencia de [$v] y hay $c\n" if $c != 1;
    $t =~ s/\Q$v\E/$n/;
    open($f, ">:raw", $r) or die "$r: $!"; print $f $t; close $f;
    print "ok  $r\n";'
}

# 1. Servidor, llave pública y nombre de la app.
cfg=libs/hbb_common/src/config.rs
cambiar "$cfg" 'pub const RENDEZVOUS_SERVERS: &[&str] = &["rs-ny.rustdesk.com"];' \
               "pub const RENDEZVOUS_SERVERS: &[&str] = &[\"$SERVIDOR\"];"
cambiar "$cfg" 'pub const RS_PUB_KEY: &str = "OeVuKk5nlHiXp+APNn0Y3pC1Iwpwn44JGqrQCsWqmBw=";' \
               "pub const RS_PUB_KEY: &str = \"$LLAVE\";"
cambiar "$cfg" 'RwLock::new("RustDesk".to_owned());' "RwLock::new(\"$NOMBRE\".to_owned());"

# 2. Cliente: solo recibir y sin botón de instalar. Los dos: tema oscuro fijo y sin la
#    línea "Powered by". El aviso de copyright y licencia (AGPL) se conserva en "Acerca de".
cambiar src/common.rs 'pub fn load_custom_client() {' 'pub fn load_custom_client() {
    {'"$SOLO_RECIBIR"'
        config::OVERWRITE_LOCAL_SETTINGS
            .write()
            .unwrap()
            .insert("theme".to_owned(), "dark".to_owned());
        config::BUILTIN_SETTINGS
            .write()
            .unwrap()
            .insert("hide-powered-by-me".to_owned(), "Y".to_owned());
    }'

# 3. Fondo con el diseño del sitio en la ventana principal.
cambiar flutter/lib/desktop/pages/desktop_home_page.dart \
  'color: Theme.of(context).colorScheme.background,' \
  "decoration: const BoxDecoration(
          color: Color(0xFF0B0C0F),
          image: DecorationImage(
              image: AssetImage('assets/mw_fondo.png'), fit: BoxFit.cover),
        ),"

# 3a. Textos de la pantalla principal en español, sin importar el idioma de Windows.
inicio=flutter/lib/desktop/pages/desktop_home_page.dart
cambiar "$inicio" 'translate("Your Desktop"),' "'Acceso remoto seguro',"
cambiar "$inicio" 'translate("desk_tip"),' \
  "'Nuestro equipo de soporte puede conectarse a tu equipo con este ID y una contraseña de un solo uso.',"

# 3b. "Acerca de": enlaces a nuestro sitio, colores de la marca y aviso de distribución.
#     Se conservan el copyright de RustDesk y el texto de la licencia (lo pide la AGPL).
acerca=flutter/lib/desktop/pages/desktop_setting_page.dart
cambiar "$acerca" "launchUrlString('https://rustdesk.com/privacy.html');" \
                  "launchUrlString('https://mexicanwebmasters.com/politica-de-privacidad/');"
cambiar "$acerca" "launchUrlString('https://rustdesk.com');" \
                  "launchUrlString('https://mexicanwebmasters.com');"
cambiar "$acerca" 'decoration: const BoxDecoration(color: Color(0xFF2c8cff)),' \
                  'decoration: const BoxDecoration(color: Color(0xFF14532D)),'
cambiar "$acerca" "                            translate('Slogan_tip')," \
"                            'Versión modificada y distribuida por Mexican Webmaster LLC.\\nCódigo fuente: github.com/mexicanwebmasters/mw-soporte-cliente',"

# 4. Logo, ícono y fondo.
cp mw/assets/logo.png      flutter/assets/logo.png
cp mw/assets/icon.png      flutter/assets/icon.png
cp mw/assets/mw_fondo.png  flutter/assets/mw_fondo.png
cp mw/assets/app_icon.ico  flutter/windows/runner/resources/app_icon.ico
cp mw/assets/app_icon.ico  res/icon.ico
cp mw/assets/tray-icon.ico res/tray-icon.ico
cp mw/assets/icon.png      res/icon.png

echo "Marca aplicada ($MODO): $NOMBRE -> $SERVIDOR"
