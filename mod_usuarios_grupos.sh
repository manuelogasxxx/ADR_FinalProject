#!/bin/bash

if [[ $EUID -ne 0 ]]; then
    echo -e "\033[1;31m[ERROR] Ejecuta este módulo como root (usa: sudo ./mod_usuarios_grupos.sh o desde sudo ./main.sh)\033[0m"
    exit 1
fi

VERDE="${VERDE:-\033[1;32m}"
CYAN="${CYAN:-\033[1;36m}"
AMARILLO="${AMARILLO:-\033[1;33m}"
ROJO="${ROJO:-\033[1;31m}"
BLANCO="${BLANCO:-\033[1;37m}"
RESET="${RESET:-\033[0m}"

CLINICA_DIR="/srv/clinica_veterinaria"
LOG_FILE="$CLINICA_DIR/logs/auditoria.log"
GROUPS_FILE="$CLINICA_DIR/logs/grupos_clinica.conf"
GRUPOS_CLINICA=("veterinarios" "recepcion" "laboratorio" "administracion")

cargar_grupos() {
    if [[ -f "$GROUPS_FILE" ]]; then
        mapfile -t GRUPOS_CLINICA < <(grep -v '^[[:space:]]*$' "$GROUPS_FILE")
    fi
}

guardar_grupos() {
    mkdir -p "$CLINICA_DIR/logs"
    printf "%s\n" "${GRUPOS_CLINICA[@]}" > "$GROUPS_FILE"
}

registrar_evento() {
    mkdir -p "$CLINICA_DIR/logs"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [${SUDO_USER:-$USER}] $1" >> "$LOG_FILE"
}

pausa() {
    echo ""
    read -p "Presiona [Enter] para continuar..."
}

seleccionar_grupo() {
    cargar_grupos
    GRUPO_SELECCIONADO=""
    local total=${#GRUPOS_CLINICA[@]}
    local opt_otro=$((total + 1))

    echo -e "\n${AMARILLO}Seleccione el área/grupo del personal:${RESET}"
    for i in "${!GRUPOS_CLINICA[@]}"; do
        echo -e "  ${VERDE}$((i + 1)))${RESET} ${GRUPOS_CLINICA[$i]}"
    done
    echo -e "  ${VERDE}$opt_otro)${RESET} Otro (crear nuevo grupo y agregarlo a la lista)"
    echo -e "  ${ROJO}0)${RESET} Ninguno"
    read -p "Número de opción: " num_grp

    if [[ "$num_grp" == "0" ]]; then
        GRUPO_SELECCIONADO=""
        return 0
    elif [[ "$num_grp" =~ ^[0-9]+$ ]] && (( num_grp >= 1 && num_grp <= total )); then
        GRUPO_SELECCIONADO="${GRUPOS_CLINICA[$((num_grp - 1))]}"
        getent group "$GRUPO_SELECCIONADO" >/dev/null || groupadd "$GRUPO_SELECCIONADO"
        return 0
    elif [[ "$num_grp" == "$opt_otro" ]]; then
        read -p "Nombre del nuevo grupo (sin espacios): " nuevo_grp
        nuevo_grp="${nuevo_grp// /_}"
        if [[ -z "$nuevo_grp" ]]; then
            echo -e "${ROJO}[!] Nombre vacío. No se asignó grupo.${RESET}"
            return 1
        fi
        getent group "$nuevo_grp" >/dev/null || groupadd "$nuevo_grp"
        if ! printf '%s\n' "${GRUPOS_CLINICA[@]}" | grep -qx "$nuevo_grp"; then
            GRUPOS_CLINICA+=("$nuevo_grp")
            guardar_grupos
        fi
        GRUPO_SELECCIONADO="$nuevo_grp"
        registrar_evento "Nuevo grupo creado desde alta de usuario: $nuevo_grp"
        echo -e "${VERDE}[OK] Grupo '$nuevo_grp' creado y añadido a la lista.${RESET}"
        return 0
    else
        echo -e "${ROJO}[!] Opción no válida. No se asignó grupo.${RESET}"
        return 1
    fi
}

inicializar_areas() {
    clear
    echo -e "${CYAN}=== INICIALIZACIÓN DE ÁREAS DE LA CLÍNICA VETERINARIA ===${RESET}"
    mkdir -p "$CLINICA_DIR"/{expedientes,radiografias,inventario_farmacia,citas_facturacion,respaldos,logs}

    cargar_grupos
    for grp in "${GRUPOS_CLINICA[@]}"; do
        getent group "$grp" >/dev/null || groupadd "$grp"
    done
    guardar_grupos

    local owner="${SUDO_USER:-root}"
    chown -R "$owner":veterinarios "$CLINICA_DIR/expedientes" "$CLINICA_DIR/radiografias"
    chown -R "$owner":laboratorio "$CLINICA_DIR/inventario_farmacia"
    chown -R "$owner":recepcion "$CLINICA_DIR/citas_facturacion"
    chown -R "$owner":"$owner" "$CLINICA_DIR/respaldos" "$CLINICA_DIR/logs"
    chmod -R 770 "$CLINICA_DIR"/{expedientes,radiografias,inventario_farmacia,citas_facturacion}
    chmod 775 "$CLINICA_DIR/respaldos" "$CLINICA_DIR/logs"

    registrar_evento "Áreas y grupos base de la clínica inicializados en $CLINICA_DIR"
    echo -e "${VERDE}[OK] Directorios y grupos base listos en $CLINICA_DIR.${RESET}"
    pausa
}

menu_usuarios() {
    while true; do
        clear
        echo -e "${CYAN}==================================================${RESET}"
        echo -e "${VERDE}         GESTIÓN DE PERSONAL (USUARIOS)           ${RESET}"
        echo -e "${CYAN}==================================================${RESET}"
        echo -e "  ${VERDE}A)${RESET} Alta de usuario"
        echo -e "  ${VERDE}B)${RESET} Baja de usuario"
        echo -e "  ${VERDE}C)${RESET} Consulta de usuarios"
        echo -e "  ${ROJO}0)${RESET} Regresar"
        echo -e "${CYAN}--------------------------------------------------${RESET}"
        read -p "Seleccione una opción [A/B/C/0]: " opc_usr

        case $opc_usr in
            A|a)
                read -p "Nombre del nuevo usuario (ej. vet_ana): " usr
                usr="${usr// /_}"
                if [[ -z "$usr" ]]; then
                    echo -e "${ROJO}[!] El nombre de usuario no puede estar vacío.${RESET}"
                elif id "$usr" &>/dev/null; then
                    echo -e "${AMARILLO}[!] El usuario '$usr' ya existe en el sistema.${RESET}"
                else
                    seleccionar_grupo
                    if [[ -n "$GRUPO_SELECCIONADO" ]]; then
                        useradd -m -G "$GRUPO_SELECCIONADO" "$usr"
                    else
                        useradd -m "$usr"
                    fi

                    read -s -p "Contraseña: " pass1
                    echo ""
                    read -s -p "Confirme contraseña: " pass2
                    echo ""
                    if [[ "$pass1" == "$pass2" ]] && [[ -n "$pass1" ]]; then
                        echo "$usr:$pass1" | chpasswd
                        registrar_evento "Alta de usuario: $usr (Grupo: ${GRUPO_SELECCIONADO:-ninguno})"
                        echo -e "${VERDE}[OK] Usuario '$usr' creado exitosamente.${RESET}"
                    else
                        echo -e "${ROJO}[!] Las contraseñas no coinciden o están vacías. El usuario se creó sin contraseña.${RESET}"
                    fi
                fi
                pausa
                ;;
            B|b)
                read -p "Nombre del usuario a dar de baja: " usr
                if [[ -z "$usr" ]] || [[ "$usr" == "root" ]]; then
                    echo -e "${ROJO}[!] Usuario no válido o protegido.${RESET}"
                elif ! id "$usr" &>/dev/null; then
                    echo -e "${ROJO}[!] El usuario '$usr' no existe.${RESET}"
                else
                    read -p "¿Confirmas eliminar al usuario '$usr' y su carpeta personal? (s/n): " conf
                    if [[ "$conf" =~ ^[sS]$ ]]; then
                        userdel -r "$usr"
                        registrar_evento "Baja de usuario: $usr"
                        echo -e "${VERDE}[OK] Usuario '$usr' eliminado.${RESET}"
                    else
                        echo -e "${AMARILLO}Operación cancelada.${RESET}"
                    fi
                fi
                pausa
                ;;
            C|c)
                read -p "Usuario a consultar (Enter para listar todo el personal): " usr
                if [[ -z "$usr" ]]; then
                    echo -e "\n${AMARILLO}Personal registrado en el sistema:${RESET}"
                    while IFS=: read -r nombre _ uid _ _ _ _; do
                        if (( uid >= 1000 )) && [[ "$nombre" != "nobody" ]]; then
                            echo -e "  - ${BLANCO}$nombre${RESET} (UID: $uid) | Grupos: $(id -Gn "$nombre")"
                        fi
                    done < /etc/passwd
                else
                    id "$usr" 2>/dev/null || echo -e "${ROJO}[!] El usuario '$usr' no existe.${RESET}"
                fi
                pausa
                ;;
            0) break ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

menu_grupos() {
    while true; do
        clear
        echo -e "${CYAN}==================================================${RESET}"
        echo -e "${VERDE}         GESTIÓN DE ÁREAS (GRUPOS)                ${RESET}"
        echo -e "${CYAN}==================================================${RESET}"
        echo -e "  ${VERDE}A)${RESET} Alta de grupo"
        echo -e "  ${VERDE}B)${RESET} Baja de grupo"
        echo -e "  ${VERDE}C)${RESET} Consulta de grupos"
        echo -e "  ${ROJO}0)${RESET} Regresar"
        echo -e "${CYAN}--------------------------------------------------${RESET}"
        read -p "Seleccione una opción [A/B/C/0]: " opc_grp

        case $opc_grp in
            A|a)
                cargar_grupos
                read -p "Nombre del nuevo grupo/área: " grp
                grp="${grp// /_}"
                if [[ -z "$grp" ]]; then
                    echo -e "${ROJO}[!] El nombre no puede estar vacío.${RESET}"
                elif getent group "$grp" >/dev/null; then
                    echo -e "${AMARILLO}[!] El grupo '$grp' ya existe.${RESET}"
                else
                    groupadd "$grp"
                    if ! printf '%s\n' "${GRUPOS_CLINICA[@]}" | grep -qx "$grp"; then
                        GRUPOS_CLINICA+=("$grp")
                        guardar_grupos
                    fi
                    registrar_evento "Alta de grupo: $grp"
                    echo -e "${VERDE}[OK] Grupo '$grp' creado y agregado a la lista.${RESET}"
                fi
                pausa
                ;;
            B|b)
                cargar_grupos
                read -p "Nombre del grupo a eliminar: " grp
                if [[ -z "$grp" ]] || ! getent group "$grp" >/dev/null; then
                    echo -e "${ROJO}[!] El grupo '$grp' no existe.${RESET}"
                else
                    groupdel "$grp"
                    local nueva_lista=()
                    for g in "${GRUPOS_CLINICA[@]}"; do
                        [[ "$g" != "$grp" ]] && nueva_lista+=("$g")
                    done
                    GRUPOS_CLINICA=("${nueva_lista[@]}")
                    guardar_grupos
                    registrar_evento "Baja de grupo: $grp"
                    echo -e "${VERDE}[OK] Grupo '$grp' eliminado.${RESET}"
                fi
                pausa
                ;;
            C|c)
                cargar_grupos
                read -p "Grupo a consultar (Enter para ver áreas de la clínica): " grp
                if [[ -z "$grp" ]]; then
                    echo -e "\n${AMARILLO}Áreas registradas de la clínica:${RESET}"
                    for g in "${GRUPOS_CLINICA[@]}"; do
                        local info
                        info=$(getent group "$g")
                        if [[ -n "$info" ]]; then
                            echo "  $info"
                        else
                            echo -e "  ${AMARILLO}$g (pendiente de crear en el sistema)${RESET}"
                        fi
                    done
                else
                    getent group "$grp" || echo -e "${ROJO}[!] El grupo '$grp' no existe.${RESET}"
                fi
                pausa
                ;;
            0) break ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

cargar_grupos

while true; do
    clear
    echo -e "${CYAN}=========================================================${RESET}"
    echo -e "${VERDE}     MÓDULO 1: GESTIÓN DE PERSONAL Y ÁREAS (CLÍNICA)     ${RESET}"
    echo -e "${CYAN}=========================================================${RESET}"
    echo -e "  ${VERDE}1)${RESET} Usuarios (Alta / Baja / Consulta)"
    echo -e "  ${VERDE}2)${RESET} Grupos / Áreas (Alta / Baja / Consulta)"
    echo -e "  ${VERDE}3)${RESET} Inicializar áreas y directorios de la Clínica"
    echo -e "  ${ROJO}0)${RESET} Volver al Menú Principal"
    echo -e "${CYAN}=========================================================${RESET}"
    read -p "Seleccione una opción [0-3]: " opc

    case $opc in
        1) menu_usuarios ;;
        2) menu_grupos ;;
        3) inicializar_areas ;;
        0) exit 0 ;;
        *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
    esac
done
