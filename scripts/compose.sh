#!/bin/sh

BASEDIR=`dirname -- "$0"` || exit $?
BASEDIR=`realpath -- "${BASEDIR}"` || exit $?

PROJECTSDIR="${BASEDIR}/../projects"
TEMPLATEDIR="${BASEDIR}/../template"
WRKDIR="${BASEDIR}/../wrkdir"

_kw()     { [ -f "$1" ] && head -1 -- "$1"; }
_flat()   { [ -f "$1" ] && tr '\n' ' ' < "$1" | tr -s ' '; }
_sedesc() { printf "%s" "$1" | sed -e 's/[\\&#]/\\&/g'; }
_inlist()
{
    local needle="$1" hay="$2" item
    for item in ${hay}; do
        [ "${item}" = "${needle}" ] && return 0
    done
    return 1
}

_subst()
{
    local file="$1"
    local k v sub value

    for k in PROJECT ALIAS NAME TAG PORT; do
        case "${k}" in
            PROJECT) v="${project}" ;;
            ALIAS)   v="${alias}" ;;
            NAME)    v="${name}" ;;
            TAG)     v="${tag}" ;;
            PORT)    v="${webport}" ;;
        esac

        v=`_sedesc "${v}"` || return $?
        sed -i '' -Ee "s#%%${k}%%#${v}#g" "${file}" || return $?
    done

    for sub in "${pd}/sub"/* "${TEMPLATEDIR}/sub"/*; do
        [ -f "${sub}" ] || continue
        value=`head -1 -- "${sub}"` || return $?
        sub="${sub##*/}"
        value=`_sedesc "${value}"` || return $?
        sed -i '' -Ee "s#%%${sub}%%#${value}#g" "${file}" || return $?
    done

    return 0
}

_port()
{
    local pdir="$1"
    local num proto host desc key entry

    num=`_kw "${pdir}/port"`
    [ -n "${num}" ] || { echo "missing: ${pdir}/port" >&2; return 1; }
    proto=`_kw "${pdir}/proto"`; : "${proto:=tcp}"
    host=`_kw "${pdir}/host"`;   : "${host:=${num}}"
    desc=`_flat "${pdir}/descr"`; desc="${desc# }"; desc="${desc% }"
    [ -n "${desc}" ] || { echo "missing: ${pdir}/descr" >&2; return 1; }

    # fjord marks a port optional only by its label; docs.ports values are
    # plain strings, a mapping there is ignored.
    [ -f "${pdir}/optional" ] && desc="${desc} (optional)"

    # The protocol is always written, even for tcp. PyYAML (dbuild) resolves
    # a bare 53:53 as a sexagesimal integer, which crashes the bundle render
    # and leaves the app published without AppJail support.
    key="${num}"
    entry="${host}:${num}/${proto}"
    if [ "${proto}" != "tcp" ]; then
        key="${num}/${proto}"
    fi

    E="${entry}" K="${key}" L="${desc}" \
    yq -i '
        .services[strenv(SVC)].ports += [strenv(E)] |
        .["x-daemonless"].docs.ports[strenv(K)] = strenv(L)
    ' "${out}" || return $?

    return 0
}

_bundle()
{
    local ajdir="${wrksrc}/.daemonless/appjail"
    local src f base mp k

    for src in "${TEMPLATEDIR}/fjord/appjail" "${fjorddir}/appjail"; do
        [ -d "${src}" ] || continue

        mkdir -p -- "${ajdir}" || return $?

        for f in "${src}"/* "${src}/.env"; do
            [ -f "${f}" ] || continue
            base="${f##*/}"

            case "${base}" in
                Makejail|template.conf|appjail-director.yml|.env) ;;
                *)
                    echo "compose.sh: ignoring ${src}/${base}: not a bundle file" >&2
                    continue
                    ;;
            esac

            cp -a -- "${f}" "${ajdir}/${base}" || return $?
            _subst "${ajdir}/${base}" || return $?
        done
    done

    [ -d "${ajdir}" ] || return 0

    # The tag is pinned through `ARG tag=`; `OPTION from=` must be literal.
    if [ -f "${ajdir}/Makejail" ]; then
        grep -q '^ARG tag=' "${ajdir}/Makejail" || {
            echo "compose.sh: ${ajdir}/Makejail: missing 'ARG tag='" >&2
            return 1
        }
        grep -q '^OPTION from=' "${ajdir}/Makejail" || {
            echo "compose.sh: ${ajdir}/Makejail: missing 'OPTION from='" >&2
            return 1
        }
        grep -q '^OPTION from=.*\${[A-Za-z_]*_from}' "${ajdir}/Makejail" && {
            echo "compose.sh: ${ajdir}/Makejail: 'OPTION from=' must name the image literally" >&2
            return 1
        }
    fi

    # fjord joins director volumes to the compose by container path; an
    # unmatched one is pruned silently.
    if [ -f "${ajdir}/appjail-director.yml" ]; then
        for mp in `yq '(.services[strenv(SVC)].volumes // [])[] | split(":") | .[1]' "${out}"`; do
            grep -Fq -- "${mp}" "${ajdir}/appjail-director.yml" || {
                echo "compose.sh: director override does not mount ${mp}: fjord would drop it" >&2
                return 1
            }
        done
    fi

    # .env is the schema of the stack's .env: a key missing here never
    # reaches the jail.
    if [ -f "${ajdir}/.env" ]; then
        for k in `yq '(.services[strenv(SVC)].environment // {}) | keys | .[]' "${out}"`; do
            grep -q "^${k}=" "${ajdir}/.env" || {
                echo "compose.sh: .env override misses ${k}: the jail would never get it" >&2
                return 1
            }
        done
    fi

    return 0
}

main()
{
    local project
    project="$1"

    if [ -z "${project}" ]; then
        for project in "${PROJECTSDIR}"/*; do
            project="${project##*/}"
            [ -d "${PROJECTSDIR}/${project}/fjord" ] || continue
            main "${project}" || exit $?
        done
        exit $?
    fi

    local pd="${PROJECTSDIR}/${project}"
    local fjorddir="${pd}/fjord"
    local wrksrc="${WRKDIR}/${project}"
    local out="${wrksrc}/compose.yaml"
    local cfg="${wrksrc}/.daemonless/config.yaml"

    [ -d "${pd}" ] || { echo "no such project: ${project}" >&2; exit 1; }
    [ -f "${pd}/broken" ] && return 0
    [ -f "${pd}/is_appjail" ] && return 0
    [ -d "${fjorddir}" ] || { echo "not a catalog project: ${project}" >&2; exit 1; }
    [ -f "${fjorddir}/exclude" ] && return 0
    [ -f "${cfg}" ] || { echo "run update.sh first: ${project}" >&2; exit 1; }

    local name alias descr upstream_url web_url category tag
    name=`_kw "${pd}/name"`;   : "${name:=${project}}"
    alias=`_kw "${pd}/alias"`; : "${alias:=${project}}"
    descr=`_flat "${pd}/descr"`; descr="${descr# }"; descr="${descr% }"
    upstream_url=`_kw "${fjorddir}/upstream_url"`
    upstream_url="${upstream_url:-https://github.com/AppJail-makejails/${project}}"
    web_url=`_kw "${fjorddir}/web_url"`
    web_url="${web_url:-${upstream_url}}"
    category=`_kw "${fjorddir}/category"`

    [ -n "${descr}" ]    || { echo "missing: ${pd}/descr" >&2; exit 1; }
    [ -n "${category}" ] || { echo "missing: ${fjorddir}/category" >&2; exit 1; }

    tag=`yq '.build.variants[] | select(.default == true) | .tag' "${cfg}" | head -1` || exit $?
    case "${tag}" in ""|null) tag="latest" ;; esac

    # fjord-level optionality, independent of the image's own `mandatory`.
    local fmandatory foptional n
    fmandatory=`_flat "${fjorddir}/mandatory"`
    foptional=`_flat "${fjorddir}/optional"`

    for n in ${fmandatory}; do
        _inlist "${n}" "${foptional}" && {
            echo "compose.sh: ${project}: ${n} is in both fjord/mandatory and fjord/optional" >&2
            exit 1
        }
    done

    for n in ${fmandatory} ${foptional}; do
        if [ ! -d "${pd}/oci/environment/${n}" ] &&
           [ ! -d "${TEMPLATEDIR}/oci/environment/${n}" ]; then
            echo "compose.sh: ${project}: unknown variable in fjord list: ${n}" >&2
            exit 1
        fi
    done

    export SVC="${project}"

    # compose.yaml: base document
    IMG="ghcr.io/appjail-makejails/${project}:${tag}" \
    T="${name}" D="${descr}" C="${category}" U="${upstream_url}" W="${web_url}" \
    yq -n '
        .services[strenv(SVC)].image = strenv(IMG) |
        .services[strenv(SVC)].restart = "unless-stopped" |
        .["x-daemonless"] = (
            {
                "title": strenv(T),
                "description": strenv(D),
                "category": strenv(C),
                "upstream_url": strenv(U),
                "web_url": strenv(W),
                "appjail": true
            } | with_entries(select(.value != ""))
        )
    ' > "${out}" || exit $?

    # ports: the web one MUST come first.
    # dbuild's director parameterizes loop.first only, positionally; fjord
    # names WEB_PORT by cit.port. Disagreeing orders map WEB_PORT to the
    # wrong container port.
    local p webdir="" webport=""

    for p in "${fjorddir}/ports"/*; do
        [ -d "${p}" ] || continue
        [ -f "${p}/web" ] && webdir="${p}"
    done

    if [ -z "${webdir}" ]; then
        for p in "${fjorddir}/ports"/*; do
            [ -d "${p}" ] || continue
            webdir="${p}"; break
        done
    fi

    if [ -n "${webdir}" ]; then
        _port "${webdir}" || exit $?
        webport=`_kw "${webdir}/port"`

        for p in "${fjorddir}/ports"/*; do
            [ -d "${p}" ] || continue
            [ "${p}" = "${webdir}" ] && continue
            _port "${p}" || exit $?
        done
    else
        # shorthand: a single web TCP port. No port at all is legal too:
        # the app installs with nothing to open.
        webport=`_kw "${fjorddir}/port"`
        if [ -n "${webport}" ]; then
            P="${webport}:${webport}/tcp" PT="${webport}" \
            yq -i '
                .services[strenv(SVC)].ports = [strenv(P)] |
                .["x-daemonless"].docs.ports[strenv(PT)] = "Web UI"
            ' "${out}" || exit $?
        fi
    fi

    # volumes.
    local v mp base hb vd
    for v in "${pd}/volumes"/*; do
        [ -d "${v}" ] || continue
        mp=`_kw "${v}/mountpoint"`
        [ -n "${mp}" ] || continue
        base="${mp##*/}"
        hb=`printf '%s' "${mp#/}" | tr '/' '_'`
        vd=`_flat "${v}/descr"`; vd="${vd# }"; vd="${vd% }"
        : "${vd:=${base}}"

        H="/containers/${project}/${hb}" MP="${mp}" VD="${vd}" \
        yq -i '
            .services[strenv(SVC)].volumes += [strenv(H) + ":" + strenv(MP)] |
            .["x-daemonless"].docs.volumes[strenv(MP)] =
                {"desc": strenv(VD), "level": "primary"}
        ' "${out}" || exit $?
    done

    # environment (project + template, inherit/empty_env aware).
    local e en ed def d t l f opt
    for e in "${pd}/oci/environment"/* "${TEMPLATEDIR}/oci/environment"/*; do
        [ -d "${e}" ] || continue
        en="${e##*/}"

        case "${e}" in
            "${pd}/oci/environment/"*)
                [ -f "${e}/inherit" ] && continue
                ed="${e}"
                ;;
            *)
                [ -f "${pd}/oci/empty_env" ] && continue
                if [ -d "${pd}/oci/environment/${en}" ] &&
                   [ ! -f "${pd}/oci/environment/${en}/inherit" ]; then
                    continue
                fi
                ed="${TEMPLATEDIR}/oci/environment/${en}"
                ;;
        esac

        def=`_kw "${ed}/default"`
        d=`_flat "${ed}/descr"`; d="${d# }"; d="${d% }"
        t=`_kw "${ed}/type"`
        l=`_kw "${ed}/level"`
        f=`_kw "${ed}/format"`

        [ -n "${d}" ] || { echo "missing: ${ed}/descr" >&2; exit 1; }

        N="${en}" V="${def}" D="${d}" T="${t}" L="${l}" F="${f}" \
        yq -i '
            .services[strenv(SVC)].environment[strenv(N)] = strenv(V) |
            .["x-daemonless"].docs.env[strenv(N)] = (
                {
                    "desc": strenv(D),
                    "type": strenv(T),
                    "level": strenv(L),
                    "format": strenv(F)
                } | with_entries(select(.value != ""))
            )
        ' "${out}" || exit $?

        if _inlist "${en}" "${fmandatory}"; then
            :
        elif _inlist "${en}" "${foptional}" ||
             { [ ! -f "${ed}/mandatory" ] && [ ! -f "${ed}/default" ]; }; then
            N="${en}" yq -i '.["x-daemonless"].docs.env[strenv(N)].optional = true' \
                "${out}" || exit $?
        fi

        if [ -f "${ed}/options" ]; then
            N="${en}" yq -i '.["x-daemonless"].docs.env[strenv(N)].options = []' \
                "${out}" || exit $?
            while IFS= read -r opt; do
                [ -n "${opt}" ] || continue
                N="${en}" O="${opt}" \
                yq -i '.["x-daemonless"].docs.env[strenv(N)].options += [strenv(O)]' \
                    "${out}" || exit $?
            done < "${ed}/options"
        fi
    done

    # cit: without it fjord drops web_port (no Open button).
    if [ -n "${webport}" ] && [ ! -f "${fjorddir}/noweb" ] && \
        [ "`yq '.cit.port // ""' "${cfg}"`" = "" ]; then
        PT="${webport}" yq -i '.cit.mode = "health" | .cit.port = env(PT)' "${cfg}" || exit $?
    fi

    # icon: vendored file, self-hosted by the catalog.
    local ext
    for ext in svg png; do
        if [ -f "${fjorddir}/icon.${ext}" ]; then
            cp -a -- "${fjorddir}/icon.${ext}" "${wrksrc}/.daemonless/logo.${ext}" || exit $?
            break
        fi
    done

    # AppJail bundle overrides.
    _bundle || exit $?

    yq -e '.services | length == 1' "${out}" > /dev/null || exit $?
    yq -e '.["x-daemonless"].appjail == true' "${out}" > /dev/null || exit $?

    return $?
}

main "$@"
