#!/bin/bash

# ==============================================================================
# PROYECTO FINAL
# Sistema de Administración del Servidor - Clínica Veterinaria
# Archivo: mod_respaldo_tar.sh (Integrante 4)
# Módulo: Respaldo de la información con Tar - Gzip / Tar - Bzip2
# ==============================================================================

# Colores: se heredan de main.sh; si el módulo se ejecuta solo, se definen aquí.
VERDE="${VERDE:-\033[1;32m}"
CYAN="${CYAN:-\033[1;36m}"
AMARILLO="${AMARILLO:-\033[1;33m}"
ROJO="${ROJO:-\033[1;31m}"
BLANCO="${BLANCO:-\033[1;37m}"
RESET="${RESET:-\033[0m}"

LOG_RESPALDOS="/var/log/respaldos_tar.log"

pausa() {
    echo ""
    read -p "Presiona [Enter] para continuar..."
}

registrar_log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') | $1" >> "$LOG_RESPALDOS" 2>/dev/null
}

encabezado() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}      📦 RESPALDOS COMPRIMIDOS (TAR - GZIP / TAR - BZIP2) 📦      ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
}

# ------------------------------------------------------------------------------
# Pide la carpeta a respaldar y valida que exista
# ------------------------------------------------------------------------------
pedir_origen() {
    local origen
    while true; do
        read -e -p "$(echo -e "${BLANCO}¿Qué carpeta desea respaldar? (ruta absoluta, 'q' para cancelar): ${RESET}")" origen
        [[ "$origen" == "q" ]] && return 1
        origen="${origen%/}"
        if [[ -z "$origen" ]]; then
            echo -e "${ROJO}[!] Debe escribir una ruta.${RESET}"
        elif [[ ! -d "$origen" ]]; then
            echo -e "${ROJO}[!] La carpeta '$origen' no existe.${RESET}"
        elif [[ ! -r "$origen" ]]; then
            echo -e "${ROJO}[!] No hay permisos de lectura sobre '$origen'.${RESET}"
        else
            ORIGEN="$(cd "$origen" && pwd)"
            return 0
        fi
    done
}

# ------------------------------------------------------------------------------
# Pide la ruta destino; si no existe ofrece crearla
# ------------------------------------------------------------------------------
pedir_destino() {
    local destino resp
    while true; do
        read -e -p "$(echo -e "${BLANCO}¿En qué ruta se depositará el respaldo? (ruta absoluta, 'q' para cancelar): ${RESET}")" destino
        [[ "$destino" == "q" ]] && return 1
        destino="${destino%/}"
        if [[ -z "$destino" ]]; then
            echo -e "${ROJO}[!] Debe escribir una ruta.${RESET}"
            continue
        fi
        if [[ ! -d "$destino" ]]; then
            read -p "$(echo -e "${AMARILLO}La ruta '$destino' no existe. ¿Desea crearla? (s/n): ${RESET}")" resp
            if [[ "$resp" =~ ^[sS]$ ]]; then
                mkdir -p "$destino" || { echo -e "${ROJO}[!] No se pudo crear la ruta.${RESET}"; continue; }
                echo -e "${VERDE}[OK] Ruta creada.${RESET}"
            else
                continue
            fi
        fi
        if [[ ! -w "$destino" ]]; then
            echo -e "${ROJO}[!] No hay permisos de escritura en '$destino'.${RESET}"
            continue
        fi
        DESTINO="$(cd "$destino" && pwd)"
        # Evitar que el respaldo quede dentro de la carpeta que se respalda
        if [[ "$DESTINO/" == "$ORIGEN/"* ]]; then
            echo -e "${ROJO}[!] El destino no puede estar dentro de la carpeta a respaldar.${RESET}"
            continue
        fi
        return 0
    done
}

# ------------------------------------------------------------------------------
# Crea el respaldo. $1 = gzip | bzip2
# ------------------------------------------------------------------------------
crear_respaldo() {
    local tipo="$1" flag ext comando
    if [[ "$tipo" == "gzip" ]]; then
        flag="z"; ext="tar.gz"; comando="gzip"
    else
        flag="j"; ext="tar.bz2"; comando="bzip2"
    fi

    encabezado
    echo -e "${AMARILLO}  >> Nuevo respaldo con TAR + ${tipo^^}${RESET}\n"

    if ! command -v "$comando" &>/dev/null; then
        echo -e "${ROJO}[!] '$comando' no está instalado. Instálelo con: apt install $comando${RESET}"
        pausa; return
    fi

    pedir_origen  || { echo -e "${AMARILLO}Operación cancelada.${RESET}"; pausa; return; }
    pedir_destino || { echo -e "${AMARILLO}Operación cancelada.${RESET}"; pausa; return; }

    local nombre_base fecha archivo tam_origen
    nombre_base="$(basename "$ORIGEN")"
    [[ "$ORIGEN" == "/" ]] && nombre_base="raiz"
    fecha="$(date '+%Y%m%d_%H%M%S')"
    archivo="$DESTINO/respaldo_${nombre_base}_${fecha}.${ext}"
    tam_origen="$(du -sh "$ORIGEN" 2>/dev/null | cut -f1)"

    echo ""
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    echo -e "  Carpeta origen : ${BLANCO}$ORIGEN${RESET} (${tam_origen})"
    echo -e "  Archivo destino: ${BLANCO}$archivo${RESET}"
    echo -e "  Compresión     : ${BLANCO}tar -c${flag}vf (${tipo})${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    read -p "$(echo -e "${AMARILLO}¿Confirmar respaldo? (s/n): ${RESET}")" resp
    [[ ! "$resp" =~ ^[sS]$ ]] && { echo -e "${AMARILLO}Operación cancelada.${RESET}"; pausa; return; }

    echo -e "\n${VERDE}Comprimiendo... esto puede tardar según el tamaño.${RESET}"
    local inicio fin
    inicio=$(date +%s)
    # -C al directorio padre para guardar rutas relativas dentro del archivo
    if tar -c${flag}f "$archivo" -C "$(dirname "$ORIGEN")" "$(basename "$ORIGEN")" 2>/tmp/err_tar_$$; then
        fin=$(date +%s)
        echo -e "${VERDE}[OK] Respaldo creado correctamente en $((fin - inicio)) s.${RESET}"
        echo -e "     Tamaño comprimido: ${BLANCO}$(du -h "$archivo" | cut -f1)${RESET}"
        echo -e "     Archivos incluidos: ${BLANCO}$(tar -t${flag}f "$archivo" | wc -l)${RESET}"
        # Verificación de integridad
        if "$comando" -t "$archivo" 2>/dev/null; then
            echo -e "     Integridad: ${VERDE}verificada ✔${RESET}"
        else
            echo -e "     Integridad: ${ROJO}ERROR, el archivo puede estar dañado${RESET}"
        fi
        registrar_log "OK | $tipo | $ORIGEN -> $archivo"
    else
        echo -e "${ROJO}[ERROR] Falló la creación del respaldo:${RESET}"
        cat /tmp/err_tar_$$
        rm -f "$archivo"
        registrar_log "ERROR | $tipo | $ORIGEN -> $archivo"
    fi
    rm -f /tmp/err_tar_$$
    pausa
}

# ------------------------------------------------------------------------------
# Lista los respaldos existentes en una ruta
# ------------------------------------------------------------------------------
listar_respaldos() {
    encabezado
    echo -e "${AMARILLO}  >> Consultar respaldos existentes${RESET}\n"
    read -e -p "$(echo -e "${BLANCO}Ruta donde buscar respaldos: ${RESET}")" ruta
    if [[ ! -d "$ruta" ]]; then
        echo -e "${ROJO}[!] La ruta no existe.${RESET}"; pausa; return
    fi
    local encontrados
    encontrados=$(find "$ruta" -maxdepth 1 -type f \( -name "*.tar.gz" -o -name "*.tgz" -o -name "*.tar.bz2" -o -name "*.tbz2" \) 2>/dev/null | sort)
    if [[ -z "$encontrados" ]]; then
        echo -e "${AMARILLO}No hay respaldos .tar.gz / .tar.bz2 en esa ruta.${RESET}"
    else
        printf "${CYAN}%-55s %-8s %s${RESET}\n" "ARCHIVO" "TAMAÑO" "FECHA"
        while IFS= read -r f; do
            printf "%-55s %-8s %s\n" "$(basename "$f")" "$(du -h "$f" | cut -f1)" "$(date -r "$f" '+%d/%m/%Y %H:%M')"
        done <<< "$encontrados"
    fi
    pausa
}

# ------------------------------------------------------------------------------
# Restaura un respaldo (detecta gzip o bzip2 por la extensión)
# ------------------------------------------------------------------------------
restaurar_respaldo() {
    encabezado
    echo -e "${AMARILLO}  >> Restaurar un respaldo${RESET}\n"
    read -e -p "$(echo -e "${BLANCO}Ruta completa del archivo de respaldo: ${RESET}")" archivo
    if [[ ! -f "$archivo" ]]; then
        echo -e "${ROJO}[!] El archivo no existe.${RESET}"; pausa; return
    fi
    local flag
    case "$archivo" in
        *.tar.gz|*.tgz)   flag="z" ;;
        *.tar.bz2|*.tbz2) flag="j" ;;
        *) echo -e "${ROJO}[!] Formato no soportado (use .tar.gz o .tar.bz2).${RESET}"; pausa; return ;;
    esac

    echo -e "\n${CYAN}Contenido (primeras 15 entradas):${RESET}"
    tar -t${flag}f "$archivo" | head -15

    read -e -p "$(echo -e "\n${BLANCO}¿En qué carpeta desea restaurar?: ${RESET}")" destino
    [[ -z "$destino" ]] && { echo -e "${ROJO}[!] Ruta vacía.${RESET}"; pausa; return; }
    mkdir -p "$destino" || { pausa; return; }
    echo -e "${AMARILLO}[!] Los archivos con el mismo nombre en '$destino' se sobrescribirán.${RESET}"
    read -p "$(echo -e "${AMARILLO}¿Confirmar restauración? (s/n): ${RESET}")" resp
    [[ ! "$resp" =~ ^[sS]$ ]] && { echo -e "${AMARILLO}Operación cancelada.${RESET}"; pausa; return; }

    if tar -x${flag}f "$archivo" -C "$destino"; then
        echo -e "${VERDE}[OK] Respaldo restaurado en $destino${RESET}"
        registrar_log "RESTAURADO | $archivo -> $destino"
    else
        echo -e "${ROJO}[ERROR] No se pudo restaurar el respaldo.${RESET}"
    fi
    pausa
}

# ------------------------------------------------------------------------------
# Menú del módulo
# ------------------------------------------------------------------------------
while true; do
    encabezado
    echo -e "${BLANCO}  Respaldo de historiales clínicos y base de datos${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    echo -e "   ${VERDE}1)${RESET} Respaldo con Tar - Gzip   (.tar.gz  | más rápido)"
    echo -e "   ${VERDE}2)${RESET} Respaldo con Tar - Bzip2  (.tar.bz2 | mayor compresión)"
    echo -e "   ${VERDE}3)${RESET} Consultar respaldos existentes"
    echo -e "   ${VERDE}4)${RESET} Restaurar un respaldo"
    echo ""
    echo -e "   ${ROJO}0)${RESET} Regresar al menú principal"
    echo -e "${CYAN}=================================================================${RESET}"
    read -p "Seleccione una opción [0-4]: " op

    case $op in
        1) crear_respaldo "gzip" ;;
        2) crear_respaldo "bzip2" ;;
        3) listar_respaldos ;;
        4) restaurar_respaldo ;;
        0) exit 0 ;;
        *) echo -e "\n${ROJO}[!] Opción no válida.${RESET}"; sleep 1.5 ;;
    esac
done