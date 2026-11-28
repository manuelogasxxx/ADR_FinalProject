#!/bin/bash

# ==============================================================================
# PROYECTO FINAL
# Sistema de Administración del Servidor - Clínica Veterinaria
# Archivo: main.sh (Menú Principal e Integrador)
# ==============================================================================

# 1. Validación de privilegios de superusuario (root)
if [[ $EUID -ne 0 ]]; then
   echo -e "\033[1;31m[ERROR] Este sistema administrativo debe ejecutarse como root (usa: sudo ./main.sh)\033[0m"
   exit 1
fi

# 2. Paleta de colores estándar exportada para todos los módulos del equipo
export VERDE="\033[1;32m"
export CYAN="\033[1;36m"
export AMARILLO="\033[1;33m"
export ROJO="\033[1;31m"
export BLANCO="\033[1;37m"
export RESET="\033[0m"

# 3. Ruta base absoluta del proyecto
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Función para ejecutar cada módulo de forma segura
ejecutar_modulo() {
    local script="$BASE_DIR/$1"
    if [[ -f "$script" ]]; then
        chmod +x "$script"
        bash "$script"
    else
        echo -e "\n${ROJO}[AVISO] El módulo '$1' aún no está integrado en $BASE_DIR.${RESET}"
        read -p "Presiona [Enter] para volver al menú principal..."
    fi
}

# 4. Bucle principal del menú
while true; do
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}   🐾 SISTEMA DE GESTIÓN DE SERVIDOR - CLÍNICA VETERINARIA 🐾   ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${BLANCO}  Servidor: $(hostname) | Fecha: $(date '+%d/%m/%Y %H:%M') | Usuario: $(whoami)${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    echo -e "${AMARILLO}  ACTIVIDADES DE GESTIÓN Y OPERACIÓN:${RESET}"
    echo -e "   ${VERDE}1)${RESET} Gestión de Personal y Áreas (Usuarios y Grupos)"
    echo -e "   ${VERDE}2)${RESET} Monitoreo de Procesos y Automatización (Cron / At)"
    echo ""
    echo -e "${AMARILLO}  RESPALDO DE HISTORIALES CLÍNICOS Y BASE DE DATOS:${RESET}"
    echo -e "   ${VERDE}3)${RESET} Respaldos Comprimidos (Tar - Gzip / Bzip2)"
    echo -e "   ${VERDE}4)${RESET} Respaldos Avanzados y Sistema Completo (Rsync / Dump-Restore USB)"
    echo ""
    echo -e "${AMARILLO}  SEGURIDAD Y MONITOREO DE RED EN TIEMPO REAL:${RESET}"
    echo -e "   ${VERDE}5)${RESET} Monitoreo Web (Nagios / Cacti)"
    echo -e "   ${VERDE}6)${RESET} Monitoreo de Tráfico y Red (Wireshark / Nmap / Iftop)"
    echo ""
    echo -e "   ${ROJO}0)${RESET} Salir del Panel Administrativo"
    echo -e "${CYAN}=================================================================${RESET}"
    read -p "Seleccione una opción [0-6]: " opcion

    case $opcion in
        1) ejecutar_modulo "mod_usuarios_grupos.sh" ;;
        2) ejecutar_modulo "mod_procesos_auto.sh" ;;
        3) ejecutar_modulo "mod_respaldo_tar.sh" ;;
        4) ejecutar_modulo "mod_respaldo_adv.sh" ;;
        5) ejecutar_modulo "mod_monitoreo_web.sh" ;;
        6) ejecutar_modulo "mod_monitoreo_red.sh" ;;
        0)
            echo -e "\n${VERDE}Cerrando sesión administrativa del servidor veterinario. ¡Hasta pronto!${RESET}"
            exit 0
            ;;
        *)
            echo -e "\n${ROJO}[!] Opción no válida. Intente de nuevo.${RESET}"
            sleep 1.5
            ;;
    esac
done