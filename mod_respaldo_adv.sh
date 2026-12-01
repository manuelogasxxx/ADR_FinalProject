#!/bin/bash

if (( EUID != 0 )); then
    printf 'Ejecuta el módulo con sudo.\n' >&2
    exit 1
fi

umask 077

error() {
    printf '[ERROR] %s\n' "$1" >&2
    return 1
}

requerir_comandos() {
    local comando
    for comando in "$@"; do
        command -v "$comando" >/dev/null || {
            error "Falta el comando $comando. Consulta los requisitos en README.md."
            return 1
        }
    done
}

pedir_directorio() {
    local ruta
    read -e -r -p "$1" ruta || return 1
    if [[ ! -d $ruta ]]; then
        error 'Indica una carpeta existente.'
        return 1
    fi
    realpath -e -- "$ruta"
}

identificar_usb() {
    local montaje dispositivo fuente transporte
    if montaje=$(findmnt -no MAJ:MIN,SOURCE --nofsroot --target "$1") &&
        read -r dispositivo fuente <<< "$montaje" &&
        transporte=$(lsblk -snro TRAN -- "$fuente" 2>/dev/null) &&
        [[ $'\n'"$transporte"$'\n' == *$'\nusb\n'* ]]; then
        printf '%s\n' "$dispositivo"
    else
        error 'La ruta debe estar en una unidad USB montada.'
    fi
}

ejecutar_restore() {
    local archivo=$1
    shift
    # restore acepta rutas remotas. Un descriptor garantiza que lea el archivo local.
    restore "$@" -f /proc/self/fd/3 3< "$archivo" </dev/null
}

crear_respaldo() (
    local origen usb montaje tipo raiz dispositivo_origen dispositivo_usb entrada_dump carpeta parcial
    requerir_comandos dump restore findmnt lsblk || return 1

    origen=$(pedir_directorio 'Carpeta de origen (/ para la partición raíz): ') || return 1
    montaje=$(findmnt -nro FSTYPE,FSROOT,MAJ:MIN --target "$origen") || return 1
    read -r tipo raiz dispositivo_origen <<< "$montaje"
    case $tipo in
        ext2|ext3|ext4) ;;
        *) error "El origen usa $tipo. dump requiere ext2, ext3 o ext4."; return 1 ;;
    esac
    if [[ $raiz != / ]]; then
        error 'El origen está en un montaje enlazado. Indica la ruta original de la carpeta.'
        return 1
    fi

    # En un punto de montaje, pasar el dispositivo respalda todo ese sistema de archivos.
    if entrada_dump=$(findmnt -nro SOURCE --mountpoint "$origen"); then
        entrada_dump=$(realpath -e -- "/dev/block/$dispositivo_origen") || return 1
        printf 'Se respaldará el sistema de archivos montado en %s (nivel 0).\n' "$origen"
    else
        entrada_dump=$origen
        printf 'Se respaldará la carpeta %s (nivel 0).\n' "$origen"
    fi

    usb=$(pedir_directorio 'Carpeta de destino dentro de la USB montada: ') || return 1
    cd -- "$usb" || return 1
    dispositivo_usb=$(identificar_usb .) || return 1
    if [[ $dispositivo_origen == "$dispositivo_usb" ]]; then
        error 'El origen y el destino deben estar en sistemas de archivos distintos.'
        return 1
    fi
    if ! sync -f -- "$origen"; then
        error 'No se pudieron sincronizar los datos del origen antes del respaldo.'
        return 1
    fi

    carpeta=$(mktemp -d -- "./respaldo-veterinaria-$(date +%Y%m%d-%H%M%S)-XXXXXX") || return 1
    parcial=$carpeta/veterinaria.dump.part
    trap 'rm -f -- "$parcial" "$carpeta/veterinaria.dump"; rmdir -- "$carpeta"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    # La redirección evita que dump interprete caracteres de la ruta USB.
    if ! dump -0 -q -f - "$entrada_dump" > "$parcial" ||
        ! ejecutar_restore "$parcial" -t > /dev/null ||
        ! mv -- "$parcial" "$carpeta/veterinaria.dump" ||
        ! sync -f -- "$carpeta"; then
        error 'No se pudo guardar y comprobar el catálogo del respaldo.'
        return 1
    fi

    trap - EXIT INT TERM
    printf 'Respaldo guardado en %s/%s/veterinaria.dump\n' "$usb" "${carpeta#./}"
)

pedir_respaldo_usb() {
    local archivo
    read -e -r -p 'Ruta del archivo .dump en la USB: ' archivo || return 1
    if [[ ! -f $archivo || ! -r $archivo ]]; then
        error 'Indica un archivo de respaldo legible.'
        return 1
    fi
    archivo=$(realpath -e -- "$archivo") || return 1
    identificar_usb "$archivo" >/dev/null || return 1
    printf '%s\n' "$archivo"
}

consultar_respaldo() {
    local archivo
    requerir_comandos restore findmnt lsblk || return 1
    archivo=$(pedir_respaldo_usb) || return 1
    ejecutar_restore "$archivo" -t
}

restaurar_respaldo() (
    local archivo destino dispositivo_usb dispositivo_destino carpeta
    requerir_comandos restore findmnt lsblk || return 1
    archivo=$(pedir_respaldo_usb) || return 1
    destino=$(pedir_directorio 'Carpeta local donde se creará la recuperación: ') || return 1
    dispositivo_usb=$(findmnt -nro MAJ:MIN --target "$archivo") || return 1
    dispositivo_destino=$(findmnt -nro MAJ:MIN --target "$destino") || return 1
    if [[ $dispositivo_usb == "$dispositivo_destino" ]]; then
        error 'La recuperación debe guardarse fuera del sistema de archivos del respaldo.'
        return 1
    fi

    carpeta=$(mktemp -d -- "$destino/recuperacion-veterinaria-XXXXXX") || return 1
    trap 'rm -rf -- "$carpeta"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    # El directorio exterior sigue siendo privado aunque restore reponga los permisos en datos.
    if ! (mkdir -- "$carpeta/datos" && cd -- "$carpeta/datos" &&
        ejecutar_restore "$archivo" -x -a -o); then
        error 'No se pudo restaurar el respaldo.'
        return 1
    fi

    trap - EXIT INT TERM
    printf 'Datos restaurados en %s/datos\n' "$carpeta"
)

while true; do
    printf '\nRESPALDO DE LA CLÍNICA VETERINARIA CON DUMP / RESTORE\n'
    printf '  1) Crear respaldo en una USB\n'
    printf '  2) Consultar el contenido de un respaldo\n'
    printf '  3) Restaurar el contenido desde la USB\n'
    printf '  0) Volver al menú principal\n'
    read -r -p 'Selecciona una opción [0-3]: ' opcion || exit 0
    case $opcion in
        1) crear_respaldo ;;
        2) consultar_respaldo ;;
        3) restaurar_respaldo ;;
        0) exit 0 ;;
        *) error 'Opción no válida.' ;;
    esac
done
