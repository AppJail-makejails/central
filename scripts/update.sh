#!/bin/sh

BASEDIR=`dirname -- "$0"` || exit $?
BASEDIR=`realpath -- "${BASEDIR}"` || exit $?

main()
{
    local project
    project="$1"

    if [ -z "${project}" ]; then
        for project in "${BASEDIR}/../projects"/*; do
            project="${project##*/}"

            main "${project}" || exit $?
        done
        exit $?
    fi

    local wrkdir
    wrkdir="${BASEDIR}/../wrkdir"

    local wrksrc
    wrksrc="${wrkdir}/${project}"

    local projectsdir
    projectsdir="${BASEDIR}/../projects"

    local projectdir
    projectdir="${projectsdir}/${project}"

    local param_name=
    if [ -f "${projectdir}/name" ]; then
        param_name=`head -1 -- "${projectdir}/name"` || exit $?
    else
        param_name="${project}"
    fi

    local param_alias=
    if [ -f "${projectdir}/alias" ]; then
        param_alias=`head -1 -- "${projectdir}/alias"` || exit $?
    else
        param_alias="${project}"
    fi

    local param_descr=
    if [ -f "${projectdir}/descr" ]; then
        param_descr=`cat -- "${projectdir}/descr"` || exit $?
    else
        echo "missing: ${projectdir}/descr" >&2
        exit 1
    fi

    local param_www=
    if [ -f "${projectdir}/www" ]; then
        param_www=`head -1 -- "${projectdir}/www"` || exit $?
    fi

    local param_logo=
    if [ -f "${projectdir}/logo" ]; then
        param_logo=`head -1 -- "${projectdir}/logo"` || exit $?
    fi

    local param_howto=
    if [ -f "${projectdir}/howto" ]; then
        param_howto=`cat -- "${projectdir}/howto"` || exit $?
    else
        echo "missing: ${projectdir}/howto" >&2
        exit 1
    fi

    local param_notes=
    if [ -f "${projectdir}/notes" ]; then
        param_notes=`cat -- "${projectdir}/notes"` || exit $?
    elif [ -f "${BASEDIR}/../templates/notes" ]; then
        param_notes=`cat -- "${BASEDIR}/../template/notes"` || exit $?
    fi

    local param_daemonless=
    if [ -f "${projectdir}/daemonless.yaml" ]; then
        param_daemonless=`cat -- "${projectdir}/daemonless.yaml"` || exit $?
    else
        param_daemonless=`cat -- "${BASEDIR}/../template/daemonless.yaml"` || exit $?
    fi

    local escape_project
    escape_project=`printf "%s" "${project}" | sed -Ee 's/#/\\\\#/g'` || exit $?

    if [ ! -f "${projectdir}/broken" ]; then
        mkdir -p -- "${wrksrc}/.github/workflows" || exit $?
        cp -a -- "${BASEDIR}/../template/workflows/build.yaml" "${wrksrc}/.github/workflows/build.yaml" || exit $?
        sed -i '' -Ee "s#%%NAME%%#${escape_project}#g" "${wrksrc}/.github/workflows/build.yaml" || exit $?

        if [ -f "${projectdir}/is_appjail" ]; then
            cp -a -- "${BASEDIR}/../template/workflows/release.yaml" "${wrksrc}/.github/workflows/release.yaml" || exit $?
            local pinned_base
            pinned_base=`head -1 -- "${BASEDIR}/../template/sub/BASE1"` || exit $?
            sed -i '' -Ee "s#%%BASE%%#${pinned_base}#g" "${wrksrc}/.github/workflows/release.yaml" || exit $?
        fi
    else
        rm -rf -- "${wrksrc}/.github" || exit $?
    fi

    if [ ! -f "${projectdir}/empty_makejail" ] && [ ! -f "${projectdir}/is_appjail" ]; then
        cp -a -- "${BASEDIR}/../template/Makejail" "${wrksrc}/Makejail" || exit $?
        sed -E -i '' \
            -e "s#%%ALIAS%%#${param_alias}#g" \
            -e "s#%%PROJECT%%#${project}#g" \
            "${wrksrc}/Makejail" || exit $?
    fi

    if [ -f "${projectdir}/is_appjail" ]; then
        cp -a -- "${BASEDIR}/../template/appjail.d" "${wrksrc}/${project}/" || exit $?
    fi

    mkdir -p -- "${wrksrc}/.daemonless" || exit $?
    printf "%s\n" "${param_daemonless}" > "${wrksrc}/.daemonless/config.yaml" || exit $?

    {
        printf "# %s\n" "${param_name}"
        printf "\n"
        printf "%s\n" "${param_descr}"
        printf "\n"

        if [ -n "${param_www}" ]; then
            printf "%s\n" "${param_www}"
            printf "\n"
        fi

        if [ -n "${param_logo}" ]; then
            printf "<img src=\"%s\" width=\"30%%\" height=\"auto\" alt=\"%s logo\">\n" \
                "${param_logo}" "${param_name}"
            printf "\n"
        fi

        if [ -f "${projectdir}/broken" ]; then
            local line

            printf "## Status\n"
            printf "\n"
            printf "> [!CAUTION]\n"
            while IFS= read -r line; do
                printf "> %s\n" "${line}"
            done < "${projectdir}/broken" || exit $?
            printf "\n"
        fi

        if [ -f "${projectdir}/is_appjail" ]; then
            printf "## How to use this AppJail\n"
        else
            printf "## How to use this Makejail\n"
        fi
        printf "\n"
        if [ -f "${projectdir}/is_appjail" ]; then
            printf "### General usage\n"
            printf "\n"

            cat -- "${BASEDIR}/../template/howto.appjail" |\
                sed -Ee "s#%%NAME%%#${escape_project}#g" || exit $?

            if [ -x "${wrksrc}/${project}/X" ]; then
                cat -- "${BASEDIR}/../template/howto.x-appjail" |\
                    sed -Ee "s#%%NAME%%#${escape_project}#g" || exit $?
            fi
        fi
        if [ -n "${param_howto}" ]; then
            printf "%s\n" "${param_howto}"
        fi
        printf "\n"

        local stage_build=false

        local stage
        for stage in "${projectdir}/arguments"/*; do
            if [ "${stage}" = "${projectdir}/arguments/*" ]; then
                break
            fi

            stage="${stage##*/}"

            if [ "${stage}" = "build" ]; then
                stage_build=true
            fi

            if [ "${stage}" != "build" ]; then
                echo "### Arguments (stage: ${stage})"
                echo
            else
                if [ ! -f "${projectdir}/is_appjail" ]; then
                    _write_stage_build
                fi
            fi

            local stagedir
            stagedir="${projectdir}/arguments/${stage}"

            local arg_name
            for arg_name in "${stagedir}"/*; do
                arg_name="${arg_name##*/}"

                local argdir
                argdir="${stagedir}/${arg_name}"

                local arg_type="optional"
                if [ -f "${argdir}/mandatory" ]; then
                    arg_type="mandatory"
                fi

                local arg_default=
                if [ -f "${argdir}/default" ]; then
                    arg_default=`head -1 -- "${argdir}/default"` || exit $?
                fi

                local arg_descr=
                if [ -f "${argdir}/descr" ]; then
                    arg_descr=`head -1 -- "${argdir}/descr"` || exit $?
                else
                    echo "missing: ${argdir}/descr" >&2
                    exit 1
                fi

                if [ -n "${arg_default}" ]; then
                    echo "* \`${arg_name}\` (default: \`${arg_default}\`): ${arg_descr}"
                else
                    echo "* \`${arg_name}\` (${arg_type}): ${arg_descr}"
                fi
            done

            echo
        done

        if ! ${stage_build}; then
            if [ ! -f "${projectdir}/is_appjail" ]; then
                _write_stage_build
                echo
            fi
        fi

        local display_env_header=true
        local envdir
        for envdir in "${projectdir}/oci/environment"/* "${BASEDIR}/../template/oci/environment"/*; do
            if [ "${envdir}" = "${projectdir}/oci/environment/*" ]; then
                continue
            fi

            if [ "${envdir}" = "${BASEDIR}/../template/oci/environment/*" ]; then
                continue
            fi

            local envdir_root
            envdir_root=`dirname -- "${envdir}"` || exit $?

            local env
            env="${envdir##*/}"

            local ignoredir

            if [ -f "${projectdir}/oci/environment/${env}/inherit" ]; then
                ignoredir="${projectdir}/oci/environment"
            elif [ -f "${projectdir}/oci/empty_env" ] || [ -f "${projectdir}/is_appjail" ]; then
                ignoredir="${BASEDIR}/../template/oci/environment"
            else
                ignoredir=
            fi

            if [ -n "${ignoredir}" ] && [ "${envdir_root}" = "${ignoredir}" ]; then
                continue
            fi

            if ${display_env_header}; then
                echo "### Environment (OCI image)"
                echo

                display_env_header=false
            fi

            local env_type="optional"
            if [ -f "${envdir}/mandatory" ]; then
                env_type="mandatory"
            fi

            local env_default=
            if [ -f "${envdir}/default" ]; then
                env_default=`head -1 -- "${envdir}/default"` || exit $?
            fi

            local env_descr=
            if [ -f "${envdir}/descr" ]; then
                env_descr=`head -1 -- "${envdir}/descr"` || exit $?
            else
                echo "missing: ${envdir}/descr" >&2
                exit 1
            fi

            if [ -n "${env_default}" ]; then
                echo "* \`${env}\` (default: \`${env_default}\`): ${env_descr}"
            else
                echo "* \`${env}\` (${env_type}): ${env_descr}"
            fi
        done

        local stage
        for stage in "${projectdir}/environment"/*; do
            if [ "${stage}" = "${projectdir}/environment/*" ]; then
                break
            fi

            stage="${stage##*/}"

            echo "### Environment (stage: ${stage})"
            echo

            local stagedir
            stagedir="${projectdir}/environment/${stage}"

            local arg_name
            for arg_name in "${stagedir}"/*; do
                arg_name="${arg_name##*/}"

                local argdir
                argdir="${stagedir}/${arg_name}"

                local arg_type="optional"
                if [ -f "${argdir}/mandatory" ]; then
                    arg_type="mandatory"
                fi

                local arg_default=
                if [ -f "${argdir}/default" ]; then
                    arg_default=`head -1 -- "${argdir}/default"` || exit $?
                fi

                local arg_descr=
                if [ -f "${argdir}/descr" ]; then
                    arg_descr=`head -1 -- "${argdir}/descr"` || exit $?
                else
                    echo "missing: ${argdir}/descr" >&2
                    exit 1
                fi

                if [ -n "${arg_default}" ]; then
                    echo "* \`${arg_name}\` (default: \`${arg_default}\`): ${arg_descr}"
                else
                    echo "* \`${arg_name}\` (${arg_type}): ${arg_descr}"
                fi
            done

            echo
        done

        local display_volume_header=true
        local volume
        for volume in "${projectdir}/volumes"/*; do
            if [ "${volume}" = "${projectdir}/volumes/*" ]; then
                break
            fi

            if ${display_volume_header}; then
                echo
                echo "### Volumes"
                echo
                echo "| Name | Owner | Group | Perm | Type | Mountpoint |"
                echo "| --- | --- | --- | --- | --- | --- |"

                display_volume_header=false
            fi

            volume="${volume##*/}"

            local volumedir
            volumedir="${projectdir}/volumes/${volume}"

            local volume_owner="\`\${PUID}\`"
            if [ -f "${volumedir}/owner" ]; then
                volume_owner=`head -1 -- "${volumedir}/owner"` || exit $?
            fi

            local volume_group="\`\${PGID}\`"
            if [ -f "${volumedir}/group" ]; then
                volume_group=`head -1 -- "${volumedir}/group"` || exit $?
            fi

            local volume_perm="-"
            if [ -f "${volumedir}/perm" ]; then
                volume_perm=`head -1 -- "${volumedir}/perm"` || exit $?
            fi

            local volume_type="-"
            if [ -f "${volumedir}/type" ]; then
                volume_type=`head -1 -- "${volumedir}/type"` || exit $?
            fi

            local volume_mountpoint="-"
            if [ -f "${volumedir}/mountpoint" ]; then
                volume_mountpoint=`head -1 -- "${volumedir}/mountpoint"` || exit $?
            fi

            echo "| ${volume} | ${volume_owner} | ${volume_group} | ${volume_perm} | ${volume_type} | ${volume_mountpoint} |"
        done

        local display_attr_main_header=true
        local attr_type
        for attr_type in user system; do
            local display_attr_header=true
            local attr
            for attr in "${projectdir}/attr/${attr_type}"/*; do
                if [ "${attr}" = "${projectdir}/attr/${attr_type}/*" ]; then
                    break
                fi

                if ${display_attr_header}; then
                    echo
                    if ${display_attr_main_header}; then
                        echo "### Attributes"

                        display_attr_main_header=false
                    fi
                    if [ "${attr_type}" = "user" ]; then
                        echo "#### User Attributes"
                    elif [ "${attr_type}" = "system" ]; then
                        echo "#### System Attributes"
                    else
                        echo "Unknown attribute type: ${attr_type}" >&2
                        exit 1
                    fi
                    echo
                    echo "| Name | Description |"
                    echo "| --- | --- |"

                    display_attr_header=false
                fi

                attr="${attr##*/}"

                local attrdir
                attrdir="${projectdir}/attr/${attr_type}/${attr}"

                local attr_name
                if [ -f "${attrdir}/name" ]; then
                    attr_name=`head -1 -- "${attrdir}/name"` || exit $?
                elif [ -f "${BASEDIR}/../template/attr/${attr_type}/${attr}/name" ]; then
                    attr_name=`head -1 -- "${BASEDIR}/../template/attr/${attr_type}/${attr}/name"` || exit $?
                else
                    attr_name="${attr}"
                fi

                local attr_descr
                if [ -f "${attrdir}/descr" ]; then
                    attr_descr="${attrdir}/descr"
                elif [ -f "${BASEDIR}/../template/attr/${attr_type}/${attr}/descr" ]; then
                    attr_descr="${BASEDIR}/../template/attr/${attr_type}/${attr}/descr"
                else
                    echo "missing: ${attrdir}/descr" >&2
                    exit 1
                fi

                local lines
                lines=`cat -- "${attr_descr}" | wc -l` || exit $?

                echo -n "| \`${attr_name}\` | "
                if [ ${lines} -gt 1 ]; then
                    local line
                    while IFS= read -r line; do
                        printf "%s<br>" "${line}"
                    done < "${attr_descr}" || exit $?
                else
                    local line
                    line=`cat -- "${attr_descr}"` || exit $?

                    printf "%s" "${line}"
                fi
                echo "|"
            done
        done

        echo
        echo "## OCI Configuration"
        echo
        echo "\`\`\`yaml"
        printf "%s\n" "${param_daemonless}"
        echo "\`\`\`"

        if [ -n "${param_notes}" ]; then
            echo
            echo "## Notes"
            echo

            printf "%s\n" "${param_notes}"
        fi
    } > "${wrksrc}/README.md" || exit $?

    local sub
    for sub in "${projectdir}/sub"/* "${BASEDIR}/../template/sub"/*; do
        if [ "${sub}" = "${projectdir}/sub/*" ]; then
            continue
        fi

        if [ "${sub}" = "${BASEDIR}/../templates/*" ]; then
            continue
        fi

        value=`head -1 -- "${sub}"` || exit $?
        sub="${sub##*/}"

        local file
        for file in README.md .daemonless/config.yaml .github/workflows/build.yaml; do
            if [ -f "${projectdir}/broken" ] && [ "${file}" = ".github/workflows/build.yaml" ]; then
                continue
            fi

            sub=`printf "%s" "${sub}" | sed -Ee 's/#/\\\\#/g'` || exit $?
            value=`printf "%s" "${value}" | sed -Ee 's/#/\\\\#/g'` || exit $?

            sed -i '' -Ee "s#%%${sub}%%#${value}#g" "${wrksrc}/${file}" || exit $?
        done
    done

    if [ -d "${projectdir}/fjord" ]; then
        "${BASEDIR}/compose.sh" "${project}" || exit $?
    fi

    return $?
}

_write_stage_build()
{
    echo "### Arguments (stage: build)"
    echo
    echo "* \`${param_alias}_from\` (default: \`ghcr.io/appjail-makejails/${project}\`): Location of OCI image. See also [OCI Configuration](#oci-configuration)."
    echo "* \`${param_alias}_tag\` (default: \`latest\`): OCI image tag. See also [OCI Configuration](#oci-configuration)."
}

main "$@"
