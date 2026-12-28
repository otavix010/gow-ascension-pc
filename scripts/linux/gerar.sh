#!/bin/bash
# Otavix: gerador do God of War Ascension no Linux (SteamOS e outras distros x86-64). Faz o mesmo que o gerar.ps1:
# o gowa.exe sai igual ao do Windows e roda pelo Proton. Os programas da engine (.exe) rodam pelo wine do Proton;
# os scripts, no python3 do sistema (num venv com o pycryptodome); a compilação, no clang-cl/lld-link com o SDK
# do Windows baixado pelo xwin.
#
# Uso: scripts/linux/gerar.sh --disco <pasta com PS3_GAME | .iso | .7z | .zip | .rar> [--update <.pkg>]
#                             [--firmware <PS3UPDAT.PUP>] [--jobs N] [--de <etapa>]
# Ferramentas em GOWA_FERR (padrão ~/.local/share/otavix/ferr; baixadas na primeira vez). O wine: OTX_WINE, senão o
# Proton mais novo da Steam (compatibilitytools.d ou steamapps/common/Proton*), senão o wine do sistema.
set -u -o pipefail
# report 1527 (29/11): aberto de dentro da Steam, o gerador herda o LD_PRELOAD do overlay (gameoverlayrenderer.so de 32
# e de 64 bits). Cada processo do wine avisava "ld.so: ... cannot be preloaded (wrong ELF class)", e esses avisos
# tomavam as últimas linhas mostradas na falha no lugar do erro de verdade. A geração não usa o overlay.
unset LD_PRELOAD
R=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$R/out/gerar_linux; mkdir -p "$OUT" "$R/dl"
LOG=$OUT/gerar.log
DISCO=''; UPDATE=''; FIRMWARE=''; JOBS=$(nproc); DE=''
while [ $# -gt 0 ]; do
    case "$1" in
        --disco) DISCO=$2; shift 2 ;;
        --update) UPDATE=$2; shift 2 ;;
        --firmware) FIRMWARE=$2; shift 2 ;;
        --jobs) JOBS=$2; shift 2 ;;
        --de) DE=$2; shift 2 ;;
        *) echo "opção desconhecida: $1"; exit 2 ;;
    esac
done
# "auto" é o mesmo que nada, como no gerar.ps1: o update e o firmware oficiais baixados pelo gerador (01/12: o
# firmware "auto" ia como nome de arquivo para o pup_libsre.py e a etapa 3 parava)
[ "$UPDATE" = auto ] && UPDATE=''
[ "$FIRMWARE" = auto ] && FIRMWARE=''

# as mesmas constantes do gerar.ps1
SHA_GOWA=813723ac4e091d79ea20ad2500b2e86cb0fd25f3736541431921273e7a77246d
SHA_LIBSRE=9e7ee6edc99b1d372686cf927b883b18f19ed4d32d1faf35e214cca4ae0737b6
# as ferramentas de compilação baixadas do GitHub (sha256 dos arquivos das releases)
SHA_LLVM=13e9975b026d431c945927960e5f8c0a47a155a2f600f57e85f4d1482620c65f
SHA_CMAKE=5a1133ff103c71eb5120e2cc3de922733e7d8a26a98ae716397e8676adb367bf
SHA_NINJA=6f98805688d19672bd699fbbfa2c2cf0fc054ac3df1f0e6a47664d963d530255
SHA_XWIN=d870eb4b2f390878af6da1ccd3cf321d22fcb72720984853b4be732ae597fc88
# report 1522: a libxml2 2.9 e a ICU 67 do Debian 11 para o lld-link, quando o sistema e a Steam não têm a cópia
SHA_DEB_LIBXML2=b29ea9026561ef0019a57b8b192bf08f725976cd1dddd3fc6bcf876840350989
SHA_DEB_ICU67=2bf5c46254f527865bfd6368e1120908755fa57d83634bd7d316c9b3cfd57303
UPDATE_URL='http://b0.ww.np.dl.playstation.net/tppkg/np/BCUS98232/BCUS98232_T76/5525fbb7b6b5456d/UP9000-BCUS98232_00-GOWABDPATCH00001-A0104-V0100-PE.pkg'
# report 1394: o servidor de atualização dos EUA pode recusar (403) conforme o país; as outras regiões servem o mesmo
# firmware (o libsre que sai dele é conferido pelo sha256 de qualquer jeito)
PUP_REGIOES='us eu uk jp au'
SERVIDOR='https://otavix-launcher.otavix-launcher-servidor.workers.dev/v1/arquivos'
ENGINE_VERSAO=$(sed -n "s/^\$ENGINE_VERSAO = '\(.*\)'.*/\1/p" "$R/gerar.ps1")
ENGINE_SHA=$(sed -n "s/^\$ENGINE_SHA = '\(.*\)'.*/\1/p" "$R/gerar.ps1")
UPDATE_SHA1=$(sed -n "s/^\$UPDATE_SHA1 = '\(.*\)'.*/\1/p" "$R/gerar.ps1")
FFMPEG_NOME=$(sed -n "s/^\$FFMPEG_NOME = '\(.*\)'.*/\1/p" "$R/gerar.ps1")
FFMPEG_SHA=$(sed -n "s/^\$FFMPEG_ESPELHO_SHA = '\(.*\)'.*/\1/p" "$R/gerar.ps1")
ENGINE_NOME=otavix-engine-ps3-$ENGINE_VERSAO

msg() { echo "[gerar] $*" | tee -a "$LOG"; }
falha() { echo "[gerar] ERRO: $*" | tee -a "$LOG"; exit 1; }
# 11/11 (report 1107: "wine falhou (veja ...gerar.log)" e nada mais): a falha diz qual programa do wine parou e traz
# as últimas linhas da saída dele, que vão para o report do launcher
ex() {
    echo "> $*" >> "$LOG"
    local antes; antes=$(wc -l < "$LOG")
    "$@" >> "$LOG" 2>&1 && return 0
    local quem; quem=$(basename "$1"); [ "$1" = "$WINE" ] && [ -n "${2:-}" ] && quem="$(basename "$2") (pelo wine do $(nome_wine "$WINE"))"
    local fim; fim=$(tail -n +$((antes + 1)) "$LOG" | grep -av -e "^\s*$" -e "ld\.so: object .* LD_PRELOAD cannot be preloaded" | tail -12)
    [ -n "$fim" ] && echo "$fim" | sed "s/^/[gerar]   /"
    falha "$quem falhou (veja $LOG)"
}
baixar() {   # url destino: retoma quedas (como o Baixar do gerar.ps1)
    local i
    for i in 1 2 3 4; do
        # report 1641: abaixo de 20 KB/s por 1 minuto (conexão travada) o curl desiste em vez de esperar para sempre
        # (o --retry já repete o parado/lento; se ainda assim deu 28, o servidor segue travado e não adianta insistir)
        curl -L --fail --retry 5 --retry-all-errors --retry-delay 3 --speed-limit 20480 --speed-time 60 -C - -o "$2" "$1" >> "$LOG" 2>&1 && return 0
        local cod=$?
        [ $cod -eq 28 ] && { msg 'o download ficou parado ou abaixo de 20 KB/s por mais de 1 minuto, mesmo tentando de novo'; return 1; }
        [ $cod -eq 33 ] && rm -f "$2"
        msg "o download caiu; tentando de novo ($i)"
    done
    return 1
}
confere() { [ -f "$2" ] && [ "$(sha256sum "$2" | cut -d' ' -f1)" = "$1" ]; }
baixar_ferr() {   # url destino sha256: deixa o arquivo inteiro e conferido, ou nenhum (report 1450: um llvm.tar.xz
    # estragado ficava na pasta e o baixar "retomava" em cima dele em toda geração seguinte)
    local t
    confere "$3" "$2" && return 0
    for t in 1 2; do
        if baixar "$1" "$2"; then
            confere "$3" "$2" && return 0
            msg 'o arquivo baixado veio diferente do esperado (sha256); baixando de novo do começo'
        fi
        rm -f "$2"
    done
    return 1
}
etapa() {   # nome função: pula as etapas feitas (marcadas), a não ser a partir de --de
    if [ -n "$DE" ] && [ "$1" \> "$DE" -o "$1" = "$DE" ]; then rm -f "$OUT/$1.ok"; fi
    if [ -f "$OUT/$1.ok" ]; then msg "$1: já feita"; return; fi
    msg "$1"; "$2"; touch "$OUT/$1.ok"
}

# ---------------------------------------------------------------------------- pré-requisitos
# o que o gerador usa do sistema (o resto ele baixa): falha logo no começo, com a lista do que falta
prerequisitos() {
    local falta='' c
    for c in curl python3 tar xz sha256sum sha1sum find; do command -v "$c" >/dev/null 2>&1 || falta="$falta $c"; done
    python3 -c 'import venv, ensurepip' >/dev/null 2>&1 || falta="$falta python3-venv"
    [ "$(uname -m)" = x86_64 ] || falha "o port precisa de um PC x86-64 (este é $(uname -m))"
    grep -qw avx2 /proc/cpuinfo || falha 'o processador não tem AVX2 (o port precisa dele; os Intel desde 2013 e os AMD desde 2015 têm)'
    [ -z "$falta" ] || falha "faltam programas do sistema:$falta (no SteamOS já vêm; em outras distros, instale pelo gerenciador de pacotes)"
    if [ -n "$DISCO" ] && [ -f "$DISCO" ] && ! command -v bsdtar >/dev/null 2>&1; then
        falha 'para abrir o arquivo do jogo (.iso/.7z/.zip/.rar) é preciso o bsdtar (pacote libarchive); ou extraia o arquivo e escolha a pasta'
    fi
    # report 1634 (12/12): uma .iso do Ubuntu escolhida por engano só ouvia "pouco espaço". Antes do espaço, o arquivo é
    # listado (o bsdtar só lê o índice): sem PS3_GAME e sem uma .iso dentro, não é o disco do jogo. Se o bsdtar não
    # consegue listar, segue como antes (o mesmo do gerar.ps1).
    if [ -n "$DISCO" ] && [ -f "$DISCO" ] && [ -z "$(ls -A "$R/disco" 2>/dev/null)" ]; then
        local lista; lista=$(bsdtar -tf "$DISCO" 2>/dev/null | head -n 200000)
        if [ -n "$lista" ] && ! printf '%s\n' "$lista" | grep -qiE '(^|/)PS3_GAME(/|$)|\.iso$'; then
            falha "o arquivo escolhido não é o disco do God of War: Ascension: dentro de $DISCO não há a pasta PS3_GAME (ele começa com: $(printf '%s\n' "$lista" | head -n 4 | tr '\n' ' ')). Escolha de novo a cópia do disco (BCUS98232, BCES01741 ou BCES01742): a pasta com PS3_GAME ou o arquivo .iso decriptado, .7z, .zip ou .rar"
        fi
    fi
    # reports 1590-1595 (06/12): a falta de espaço para extrair o arquivo do disco e a .iso criptografada (Redump) só
    # paravam a geração na etapa 2_jogo; agora as duas são conferidas aqui (o mesmo do gerar.ps1). Uma .iso é lida
    # direto (ISO 9660: o sistema de arquivos de um disco de PS3 não é cifrado nem nas cópias criptografadas, o conteúdo
    # dos arquivos é); todo .PSARC de uma cópia decriptada começa com "PSAR". O que não der para ler fica para a etapa 2.
    local precisa=15 oque='a geração precisa de uns 15 GB'
    if [ -n "$DISCO" ] && [ -f "$DISCO" ] && [ -z "$(ls -A "$R/disco" 2>/dev/null)" ]; then
        precisa=51; oque='a geração precisa de uns 15 GB, mais uns 35 GB para extrair o arquivo do disco'
    fi
    local livre; livre=$(df -Pk "$R" | awk 'NR==2{print int($4/1048576)}')
    [ "${livre:-99}" -ge "$precisa" ] || falha "pouco espaço em $(df -P "$R" | awk 'NR==2{print $6}'): ${livre} GB livres, e $oque"
    case "$DISCO" in
        *.[iI][sS][oO]) [ -f "$DISCO" ] || return 0 ;;
        *) return 0 ;;
    esac
    local cab; cab=$(python3 - "$DISCO" 2>/dev/null <<'PYISO'
import struct, sys
def cab(iso, caminho):
    with open(iso, 'rb') as f:
        f.seek(16 * 2048); s = f.read(2048)
        if len(s) < 2048 or s[0] != 1 or s[1:6] != b'CD001': return None
        lba, tam = struct.unpack_from('<I', s, 158)[0], struct.unpack_from('<I', s, 166)[0]
        for nome in caminho:
            if tam > 4 << 20: return None
            f.seek(lba * 2048); d = f.read(tam); i = 0; achou = False
            while i < len(d):
                n = d[i]
                if n == 0: i = (i // 2048 + 1) * 2048; continue
                if i + 33 > len(d): break
                nr = d[i + 33:i + 33 + d[i + 32]].decode('ascii', 'replace').split(';')[0].rstrip('.')
                if nr.upper() == nome:
                    lba, tam = struct.unpack_from('<I', d, i + 2)[0], struct.unpack_from('<I', d, i + 10)[0]
                    achou = True; break
                i += n
            if not achou: return None
        f.seek(lba * 2048); return f.read(4)
for nome in ('GAME.PSARC', 'SHELL.PSARC'):
    c = cab(sys.argv[1], ('PS3_GAME', 'USRDIR', nome))
    if c is not None:
        print('%s %s' % (nome, 'ok' if c == b'PSAR' else 'cifrado')); break
PYISO
)
    case "$cab" in
        *' cifrado') falha "a sua cópia do jogo está criptografada (o ${cab% *} da .iso não começa como um pacote do jogo; é o caso das .iso da Redump, feitas para gravar em disco). O port precisa de uma cópia decriptada: a pasta com PS3_GAME tirada do seu PS3 ou do RPCS3, ou uma .iso decriptada." ;;
    esac
}
prerequisitos

# uma geração por vez nesta pasta (report 1450: uma segunda geração, aberta com a primeira ainda baixando o LLVM,
# gravou no mesmo arquivo e estragou o download das duas). Pelo PID e não por flock: o wineserver herdaria a trava.
TRAVA=$OUT/gerar.pid
if [ -f "$TRAVA" ]; then
    outro=$(cat "$TRAVA" 2>/dev/null)
    if [ -n "$outro" ] && [ "$outro" != "$$" ] && tr '\0' ' ' 2>/dev/null < "/proc/$outro/cmdline" | grep -q 'gerar\.sh'; then
        falha "já há uma geração rodando nesta pasta (processo $outro): espere ela terminar (o download do LLVM, 1,5 GB, pode levar meia hora) ou feche-a antes de gerar de novo"
    fi
fi
echo $$ > "$TRAVA"
trap 'rm -f "$TRAVA"' EXIT

# ---------------------------------------------------------------------------- ferramentas
F=${GOWA_FERR:-$HOME/.local/share/otavix/ferr}
export GOWA_FERR=$F
# Reports 1586/1587 (06/12): o laço antigo, "for w in $(ls -dt ...)", partia nos espaços os Protons da Steam ("Proton -
# Experimental", "Proton 11.0", "Proton Hotfix"), que nunca eram achados; com só um GE-Proton 6.21 em
# compatibilitytools.d, o gerador usava o wine 6.21, em que o pkg.exe (Python empacotado) não abre ("init_sys_streams
# ... Invalid handle"). Agora, pela ordem, só com wine 7 ou mais novo (pelo "wine --version"):
#   1. o de compatibilitytools.d (GE-Proton e afins) mais recente, como antes;
#   2. senão, um Proton da Steam (com espaço no nome também): o de wine mais novo, e no empate o build mais novo;
#   3. senão, o wine do sistema.
# Só com wine antigo, o gerador para e explica o que instalar (aviso_wine_antigo). O OTX_WINE do usuário vale como está.
# Report 1609 (07/12, Steam Deck): com o "Proton-CachyOS Latest" mais recente que o GE-Proton11-5 em compatibilitytools.d,
# o gerador escolhia o CachyOS, e o wine dele, chamado direto, nem abria ("could not load kernel32.dll, status c0000135";
# o pkg.exe parava no passo 2). Agora, no grupo 1, o GE-Proton vem antes dos outros, e cada candidato passa por um teste
# (um "cmd /c echo" no prefixo da geração) antes de ser usado: se não roda, o gerador fecha o wineserver dele, refaz o
# prefixo (o nosso, não o do GOWA_WINEPREFIX) e tenta o próximo da lista. A falha de um programa do wine diz qual Proton foi.
WINE_MIN=7
wine_major() { "$1" --version 2>/dev/null | sed -n 's/^wine-\([0-9][0-9]*\).*/\1/p' | head -1; }
candidatos_wine() {   # "grupo caminho" por linha
    local w
    for w in "$HOME"/.local/share/Steam/compatibilitytools.d/*/files/bin/wine \
             "$HOME"/.steam/steam/compatibilitytools.d/*/files/bin/wine \
             "$HOME"/.var/app/com.valvesoftware.Steam/.local/share/Steam/compatibilitytools.d/*/files/bin/wine \
             /usr/share/steam/compatibilitytools.d/*/files/bin/wine; do
        [ -x "$w" ] && printf '1 %s\n' "$w"
    done
    for w in "$HOME"/.local/share/Steam/steamapps/common/Proton*/files/bin/wine \
             "$HOME"/.steam/steam/steamapps/common/Proton*/files/bin/wine \
             "$HOME"/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/Proton*/files/bin/wine; do
        [ -x "$w" ] && printf '2 %s\n' "$w"
    done
    # reports 1387/1388 (20/11, CachyOS): sem Proton achado, o wine do sistema gerava o jogo, mas o D3D12 dele não abre a
    # engine (D3D12CreateDevice falhou; numa outra vez "free(): invalid size"). Ele ainda serve para os programas da
    # geração; o jogar (etapa 7) para e explica.
    w=$(command -v wine) && printf '3 %s\n' "$w"
}
# a pasta do Proton de um wine (três pastas acima de files/bin/wine); para o wine do sistema, o caminho dele
nome_wine() { local d; d=$(dirname "$(dirname "$(dirname "$1")")"); [ -d "$d/files" ] && basename "$d" || echo "$1"; }
wines_ordenados() {   # os candidatos na ordem de preferência, um por linha; os de wine antigo vão para o fim
    local g w m t v sub
    while read -r g w; do
        [ -n "$w" ] || continue
        m=$(wine_major "$w"); m=${m:-0}
        v=0; [ "$m" -ge "$WINE_MIN" ] || v=1
        # o build: o 1º campo do arquivo version do Proton (data do build); sem ele, a data do arquivo
        t=$(cut -d' ' -f1 "$(dirname "$(dirname "$(dirname "$w")")")/version" 2>/dev/null)
        case "$t" in ''|*[!0-9]*) t=$(stat -c %Y "$w" 2>/dev/null || echo 0) ;; esac
        sub=0
        if [ "$g" = 1 ]; then   # grupo 1: o GE-Proton antes dos outros; entre eles, o mais recente, como antes
            m=0; t=$(stat -c %Y "$w" 2>/dev/null || echo 0)
            case "$(nome_wine "$w")" in GE-Proton*) ;; *) sub=1 ;; esac
        fi
        printf '%d %d %d %d %d %s
' "$v" "$g" "$sub" "$m" "$t" "$w"
    done < <(candidatos_wine) | sort -k1,1n -k2,2n -k3,3n -k4,4nr -k5,5nr | cut -d' ' -f6-
}
# o wine roda um programa dele no prefixo da geração (na primeira vez ele prepara o prefixo, ~1 min)
wine_funciona() {
    mkdir -p "$WINEPREFIX"
    echo "> teste do wine: $1" >> "$LOG"
    timeout 600 env WINEPREFIX="$WINEPREFIX" WINEDEBUG=-all "$1" cmd.exe /c echo gowa-wine-ok < /dev/null 2>> "$LOG"         | tee -a "$LOG" | grep -q gowa-wine-ok
}
achar_wine() {   # saída: o caminho do wine escolhido; as mensagens vão para o stderr e o log
    [ -n "${OTX_WINE:-}" ] && [ -x "$OTX_WINE" ] && { echo "$OTX_WINE"; return; }
    local w tentados='' n=0
    while IFS= read -r w; do
        [ -n "$w" ] || continue
        n=$((n + 1))
        msg "conferindo o wine do $(nome_wine "$w") (na primeira vez ele prepara a pasta dele)" >&2
        if wine_funciona "$w"; then echo "$w"; return; fi
        msg "o wine do $(nome_wine "$w") não rodou aqui; tento o próximo" >&2
        tentados="$tentados, $(nome_wine "$w")"
        if [ -x "$(dirname "$w")/wineserver" ]; then   # fecha e espera o wineserver dele, para o prefixo poder ser apagado
            WINEPREFIX=$WINEPREFIX "$(dirname "$w")/wineserver" -k >> "$LOG" 2>&1
            WINEPREFIX=$WINEPREFIX timeout 30 "$(dirname "$w")/wineserver" -w >> "$LOG" 2>&1
        fi
        [ -z "${GOWA_WINEPREFIX:-}" ] && rm -rf "$WINEPREFIX"   # um prefixo começado por um wine que não roda
    done < <(wines_ordenados)
    [ "$n" -gt 0 ] && falha "nenhum wine/Proton achado rodou os programas da geração (tentei: ${tentados#, }; detalhes em $LOG). Na Steam, instale o \"Proton Experimental\" (Biblioteca > Ferramentas) ou o GE-Proton e gere de novo; ou defina OTX_WINE com o caminho de um wine que funcione" >&2
    return 0   # nenhum candidato: a mensagem de "nenhum Proton achado" vem logo abaixo
}
# o escolhido abaixo do mínimo (não havia outro): para e diz o que foi achado e o que instalar
aviso_wine_antigo() {
    local m; m=$(wine_major "$1"); m=${m:-0}
    [ "$m" -ge "$WINE_MIN" ] && return 0
    local w l=''
    local g; while read -r g w; do [ -n "$w" ] && l="$l; $("$w" --version 2>/dev/null || echo '?') em $w"; done < <(candidatos_wine)
    falha "só achei wine/Proton antigo demais para os programas da geração (precisa do wine $WINE_MIN ou mais novo; achados${l#;}). Na Steam, instale o \"Proton Experimental\" (Biblioteca > Ferramentas) ou um GE-Proton recente e gere de novo; ou defina OTX_WINE com o caminho de um wine novo"
}
# o wine achado é de um Proton (tem o script proton três pastas acima)
wine_do_proton() { [ -x "$(dirname "$(dirname "$(dirname "$1")")")/proton" ]; }
# baixa um .deb do Debian (o pool atual e o arquivo de versões antigas) e põe em libextra as bibliotecas pedidas
deb_libs() {   # nome sha256 caminho_no_pool bibliotecas...
    local d=$1 h=$2 p=$3 m; shift 3
    for m in https://deb.debian.org/debian/pool/main https://archive.debian.org/debian/pool/main; do
        baixar_ferr "$m/$p/$d" "$d" "$h" && break
    done
    confere "$h" "$d" || return 1
    python3 - "$d" libextra "$@" <<'EOF' || { rm -f "$d"; return 1; }
import io, os, sys, tarfile
deb, dest, nomes = sys.argv[1], sys.argv[2], sys.argv[3:]
b = open(deb, 'rb').read()
if b[:8] != b'!<arch>\n':
    sys.exit('não é um .deb')
i, dados = 8, None
while i + 60 <= len(b):
    nome, tam = b[i:i + 16].decode().strip().rstrip('/'), int(b[i + 48:i + 58])
    if nome.startswith('data.tar'):
        dados = b[i + 60:i + 60 + tam]
    i += 60 + tam + (tam & 1)
if dados is None:
    sys.exit('o .deb não tem data.tar')
with tarfile.open(fileobj=io.BytesIO(dados)) as t:
    membros = {os.path.normpath(m.name): m for m in t.getmembers()}
    for n in nomes:
        c = os.path.normpath('./usr/lib/x86_64-linux-gnu/' + n)
        for _ in range(8):   # segue os links (libxml2.so.2 -> libxml2.so.2.9.10)
            m = membros.get(c)
            if m is None or not m.issym():
                break
            c = os.path.normpath(os.path.join(os.path.dirname(c), m.linkname))
        if m is None or not m.isfile():
            sys.exit(f'{n} não está no .deb')
        with open(os.path.join(dest, n + '.tmp'), 'wb') as f:
            f.write(t.extractfile(m).read())
        os.replace(os.path.join(dest, n + '.tmp'), os.path.join(dest, n))
EOF
    rm -f "$d"
}
libxml_debian() {
    deb_libs libxml2_2.9.10+dfsg-6.7+deb11u4_amd64.deb $SHA_DEB_LIBXML2 libx/libxml2 libxml2.so.2 &&
    deb_libs libicu67_67.1-7_amd64.deb $SHA_DEB_ICU67 i/icu libicuuc.so.67 libicudata.so.67
}
ferramentas() {
    mkdir -p "$F"; cd "$F" || falha "não deu para criar $F"
    # a pasta das ferramentas é a mesma para os ports do Ascension, do PSP e do PS2: duas gerações ao mesmo tempo (de
    # jogos diferentes) baixariam o mesmo arquivo juntas (o report 1450 entre ports). Uma espera a outra só aqui, onde não
    # roda wine (o wineserver herdaria a trava)
    exec 9>"$F/.trava"
    if command -v flock >/dev/null 2>&1 && ! flock -n 9; then
        msg 'outra geração está baixando as ferramentas: esperando ela terminar'
        flock 9
    fi
    [ -x llvm/bin/clang-cl ] || { msg 'baixando o LLVM 19.1.5 (1,5 GB)'; baixar_ferr https://github.com/llvm/llvm-project/releases/download/llvmorg-19.1.5/LLVM-19.1.5-Linux-X64.tar.xz llvm.tar.xz $SHA_LLVM && mkdir -p llvm && tar -C llvm --strip-components=1 -xf llvm.tar.xz && rm llvm.tar.xz || { rm -rf llvm.tar.xz llvm; falha 'o LLVM não baixou'; }; }
    [ -x cmake/bin/cmake ] || { msg 'baixando o CMake'; baixar_ferr https://github.com/Kitware/CMake/releases/download/v3.31.6/cmake-3.31.6-linux-x86_64.tar.gz cmake.tgz $SHA_CMAKE && mkdir -p cmake && tar -C cmake --strip-components=1 -xzf cmake.tgz && rm cmake.tgz || { rm -rf cmake.tgz cmake; falha 'o CMake não baixou'; }; }
    [ -x ninja ] || { msg 'baixando o Ninja'; baixar_ferr https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-linux.zip ninja.zip $SHA_NINJA && python3 -c "import zipfile;zipfile.ZipFile('ninja.zip').extractall('.')" && chmod +x ninja && rm ninja.zip || { rm -f ninja.zip ninja; falha 'o Ninja não baixou'; }; }
    [ -x xwin ] || { msg 'baixando o xwin'; baixar_ferr https://github.com/Jake-Shadle/xwin/releases/download/0.10.0/xwin-0.10.0-x86_64-unknown-linux-musl.tar.gz xwin.tgz $SHA_XWIN && tar --strip-components=1 -xzf xwin.tgz && rm xwin.tgz || { rm -f xwin.tgz xwin; falha 'o xwin não baixou'; }; }
    [ -d winsdk/crt/include ] || { msg 'baixando o CRT e o Windows SDK da Microsoft (licença da Microsoft aceita, como no Visual Studio)'; ./xwin --accept-license --arch x86_64 splat --output winsdk >> "$LOG" 2>&1 || falha 'o xwin não baixou o SDK'; }
    # o lld-link/llvm-mt querem libxml2.so.2 (ICU 67), que distros novas não têm: a cópia do runtime da Steam
    mkdir -p libextra
    if ! LD_LIBRARY_PATH=libextra ldd llvm/bin/lld >/dev/null 2>&1 || LD_LIBRARY_PATH=libextra ldd llvm/bin/lld | grep -q 'not found'; then
        local rt
        # 14/11 (report 1202): também a Steam pelo Flatpak e o ~/.steam/root (outra pasta da Steam)
        rt=$(ls -d "$HOME"/.local/share/Steam/steamrt64/steam-runtime-steamrt/steamrt3c_platform_*/files/lib/x86_64-linux-gnu \
                   "$HOME"/.local/share/umu/steamrt3/sniper_platform_*/files/lib/x86_64-linux-gnu \
                   "$HOME"/.local/share/Steam/steamapps/common/SteamLinuxRuntime_sniper/sniper_platform_*/files/lib/x86_64-linux-gnu \
                   "$HOME"/.steam/root/steamrt64/steam-runtime-steamrt/steamrt3c_platform_*/files/lib/x86_64-linux-gnu \
                   "$HOME"/.steam/root/steamapps/common/SteamLinuxRuntime_sniper/sniper_platform_*/files/lib/x86_64-linux-gnu \
                   "$HOME"/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamrt64/steam-runtime-steamrt/steamrt3c_platform_*/files/lib/x86_64-linux-gnu \
                   "$HOME"/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/SteamLinuxRuntime_sniper/sniper_platform_*/files/lib/x86_64-linux-gnu \
                   2>/dev/null | head -1)
        for l in libxml2.so.2 libicuuc.so.67 libicudata.so.67; do
            [ -e libextra/$l ] && continue
            local s; s=$(ls "$rt"/$l* /usr/lib/$l* /usr/lib64/$l* /usr/lib/x86_64-linux-gnu/$l* 2>/dev/null | head -1)
            [ -n "$s" ] && cp -L "$s" libextra/$l
        done
        # 28/11 (report 1522, SteamOS): sem a cópia no sistema nem na Steam, baixa as mesmas versões do Debian 11
        # (libxml2 2.9.10 e ICU 67, as do runtime da Steam), conferidas pelo sha256, e tira só as bibliotecas
        if LD_LIBRARY_PATH=libextra ldd llvm/bin/lld | grep -q 'not found'; then
            msg 'baixando a libxml2 2.9 e a ICU 67 do Debian (o lld-link do LLVM oficial precisa delas)'
            libxml_debian || msg 'a libxml2 do Debian não baixou'
        fi
        if LD_LIBRARY_PATH=libextra ldd llvm/bin/lld | grep -q 'not found'; then
            local faltam; faltam=$(LD_LIBRARY_PATH=libextra ldd llvm/bin/lld | grep 'not found' | awk '{print $1}' | tr '\n' ' ')
            # distros novas trazem só o libxml2 2.14+ (libxml2.so.16), que o LLVM oficial não usa
            if ls /usr/lib/libxml2.so.16* /usr/lib64/libxml2.so.16* /usr/lib/x86_64-linux-gnu/libxml2.so.16* >/dev/null 2>&1; then
                falha "o lld-link precisa de: ${faltam}e esta distro só tem o libxml2 novo (libxml2.so.16). Instale o pacote de compatibilidade do libxml2 antigo (Arch, CachyOS, Manjaro: libxml2-legacy; outras: o libxml2 2.9 a 2.13) ou abra a Steam uma vez (o runtime dela traz a cópia) e gere de novo"
            fi
            falha "o lld-link precisa de: ${faltam}(instale o libxml2 2.9 a 2.13 da sua distro, ou abra a Steam uma vez e gere de novo)"
        fi
    fi
    # report 1668: o python do sistema mudou de versão ou a pasta pessoal mudou de nome, e o venv ficou sem o python dele
    # ou sem o pycryptodome: o que não importa o Crypto é refeito do zero (o pip pelo python -m: o script pip guarda o
    # caminho antigo). Dentro da trava: a pasta é a mesma para os outros ports
    if ! venv/bin/python -c 'import Crypto' 2>/dev/null; then
        rm -rf venv
        python3 -m venv venv >> "$LOG" 2>&1 || falha 'python3 -m venv falhou (instale o python3 com venv)'
        venv/bin/python -m pip install -q pycryptodome >> "$LOG" 2>&1 || falha 'o pycryptodome não instalou'
    fi
    exec 9>&-
    cd "$R"
}
# report 1668 (22/12): a marca 1_ferramentas.ok fica na pasta do port, e as ferramentas, na pasta pessoal. Com o port
# levado para outro usuário ou sistema (/home/bc -> /home/bczinha), a etapa era pulada sem ferramenta nenhuma, e a
# 5_spu parava em "venv/bin/python: Arquivo ou diretório inexistente" em toda tentativa. Diz o que falta (vazio = tudo
# certo); é o mesmo que a etapa confere e refaz
ferramentas_faltando() {
    local x f=''
    for x in llvm/bin/clang-cl cmake/bin/cmake ninja xwin; do [ -x "$F/$x" ] || f="$f $x"; done
    [ -d "$F/winsdk/crt/include" ] || f="$f winsdk"
    "$F/venv/bin/python" -c 'import Crypto' >/dev/null 2>&1 || f="$f venv"
    if [ -x "$F/llvm/bin/lld" ] && LD_LIBRARY_PATH=$F/libextra ldd "$F/llvm/bin/lld" 2>/dev/null | grep -q 'not found'; then f="$f libxml2"; fi
    echo "${f# }"
}
WINE_ESCOLHIDO=${OTX_WINE:-}
WINEPREFIX=${GOWA_WINEPREFIX:-$R/out/wineprefix}
WINE=$(achar_wine) || exit 1
[ -n "$WINE" ] || falha 'nenhum Proton achado: na Steam, instale o "Proton Experimental" ou o GE-Proton (ou defina OTX_WINE com o caminho de um wine)'
[ -n "$WINE_ESCOLHIDO" ] && [ "$WINE_ESCOLHIDO" = "$WINE" ] || aviso_wine_antigo "$WINE"   # o OTX_WINE do usuário vale como está
if [ -f "$OUT/1_ferramentas.ok" ]; then
    FALTAM=$(ferramentas_faltando)
    if [ -n "$FALTAM" ]; then
        msg "1_ferramentas: já tinha sido feita, mas falta em $F: $FALTAM; preparando de novo"
        rm -f "$OUT/1_ferramentas.ok"
    fi
fi
etapa 1_ferramentas ferramentas
PY=$F/venv/bin/python
export OTX_WINE=$WINE WINEDEBUG=-all WINEPREFIX=${GOWA_WINEPREFIX:-$R/out/wineprefix}
mkdir -p "$WINEPREFIX"
msg "wine: $WINE ($("$WINE" --version 2>/dev/null))"
# um .exe da engine pelo wine; uma falha para o gerador. Report 1629 (port no cartão SD, /run/media/...): o wine dá
# uma letra (D:) à mídia removível, e com a pasta atual nela os caminhos /run/media/... viravam D:\run\media\... (que
# não existe; o spu_workloads.exe registrava 0/0 imagens). Rodando da raiz (/ = Z:\), um caminho absoluto chega
# sempre como Z:\..., esteja o port onde estiver; os caminhos passados aqui são todos absolutos (do $R).
eng() { local p=$1; shift; ( cd / && ex "$WINE" "$R/engine/bin/$p" "$@" < /dev/null ) || exit 1; }   # 1586: entrada padrão válida
# um zip feito no Windows pode ter os nomes com \ (o pacote da engine): vira pasta; nada sai da pasta de destino
extrair_zip() {
    python3 - "$1" "$2" <<'EOF'
import os, sys, zipfile
dest = os.path.realpath(sys.argv[2])
with zipfile.ZipFile(sys.argv[1]) as z:
    for i in z.infolist():
        nome = i.filename.replace('\\', '/')
        alvo = os.path.realpath(os.path.join(dest, nome))
        if not (alvo == dest or alvo.startswith(dest + os.sep)):
            sys.exit(f'caminho fora da pasta no zip: {i.filename}')
        if nome.endswith('/'):
            os.makedirs(alvo, exist_ok=True); continue
        os.makedirs(os.path.dirname(alvo), exist_ok=True)
        with z.open(i) as f, open(alvo, 'wb') as g:
            g.write(f.read())
EOF
}

# ---------------------------------------------------------------------------- engine e FFmpeg
# 12/11: a identidade do TRADUTOR de uma pasta de engine (como o Id-Tradutor do gerar.ps1): o tradutor_sha256 do
# manifesto (fontes e dados do tradutor; não muda quando só o runtime muda) ou, nas engines até a 0.12.1, o MD5 do
# manifesto inteiro. Vazio sem engine.
tradutor_id() {
    local m=$1/manifesto.json
    [ -f "$m" ] || return 0
    local t; t=$(grep -o '"tradutor_sha256": *"[0-9a-f]*"' "$m" | grep -o '[0-9a-f]\{64\}')
    if [ -n "$t" ]; then echo "tradutor $t"; else echo "manifesto $(md5sum < "$m" | cut -d' ' -f1)"; fi
}
ENGINE_TROCA=0
engine_ffmpeg() {
    local zip=$R/dl/$ENGINE_NOME.zip
    if ! confere "$ENGINE_SHA" "$zip"; then
        msg "baixando a Otavix Engine PS3 $ENGINE_VERSAO"
        baixar "$SERVIDOR/engine/ps3/$ENGINE_NOME.zip" "$zip" || falha 'a engine não baixou'
        confere "$ENGINE_SHA" "$zip" || { rm -f "$zip"; falha 'a engine baixada não confere (sha256)'; }
    fi
    rm -rf "$R/engine.novo"; mkdir -p "$R/engine.novo"
    extrair_zip "$zip" "$R/engine.novo" || falha 'o zip da engine não abriu'
    local id_antes id_depois; id_antes=$(tradutor_id "$R/engine"); id_depois=$(tradutor_id "$R/engine.novo")
    rm -rf "$R/engine"; mv "$R/engine.novo" "$R/engine"
    echo "$ENGINE_SHA" > "$R/engine/pacote.sha256"
    if [ "$ENGINE_TROCA" = 1 ]; then
        # com o MESMO tradutor (tradutor_sha256 igual) a tradução continua valendo: só o jogo é recompilado
        if [ "${id_antes%% *}" = tradutor ] && [ "$id_antes" = "$id_depois" ]; then
            msg "engine $ENGINE_VERSAO nova com o mesmo tradutor: só o jogo será recompilado (a tradução continua valendo)"
            rm -f "$OUT"/6_*.ok "$OUT"/7_*.ok
        else
            msg "engine $ENGINE_VERSAO nova: a libsre, o PPU e as SPUs serão traduzidos de novo e o jogo recompilado"
            rm -f "$OUT"/3_*.ok "$OUT"/4_*.ok "$OUT"/5_*.ok "$OUT"/6_*.ok "$OUT"/7_*.ok
        fi
    fi
    local ff=$R/dl/ffmpeg9/$FFMPEG_NOME
    if [ ! -d "$ff/include/libavcodec" ]; then
        msg 'baixando o FFmpeg 9 (LGPL)'
        baixar "$SERVIDOR/terceiros/ffmpeg/$FFMPEG_NOME.zip" "$R/dl/ffmpeg.zip" || falha 'o FFmpeg não baixou'
        confere "$FFMPEG_SHA" "$R/dl/ffmpeg.zip" || { rm -f "$R/dl/ffmpeg.zip"; falha 'o FFmpeg baixado não confere'; }
        mkdir -p "$R/dl/ffmpeg9"
        extrair_zip "$R/dl/ffmpeg.zip" "$R/dl/ffmpeg9" && rm -f "$R/dl/ffmpeg.zip"
    fi
}
# 12/11: uma engine nova (outra versão no gerar.ps1) é instalada de novo e a libsre, o PPU, as SPUs e o jogo são
# refeitos, como no gerar.ps1 (pacote.sha256). Antes, a marca 1_engine.ok de uma geração antiga ficava e a engine
# nunca era trocada numa instalação que já tinha gerado uma vez.
if [ -f "$OUT/1_engine.ok" ] && [ "$(cat "$R/engine/pacote.sha256" 2>/dev/null)" != "$ENGINE_SHA" ]; then
    rm -f "$OUT/1_engine.ok"; ENGINE_TROCA=1   # o que mais refazer, o engine_ffmpeg decide pelo tradutor
fi
etapa 1_engine engine_ffmpeg

# ---------------------------------------------------------------------------- disco, update e o executável do jogo
# a pasta do disco (a que tem PS3_GAME/USRDIR) na escolhida, nela mesma (PS3_GAME ou USRDIR escolhidos) ou até 4 níveis abaixo
achar_ps3game() {
    local r=${1%/} b p
    [ -d "$r" ] || return 1
    [ -d "$r/PS3_GAME/USRDIR" ] && { echo "$r"; return 0; }
    b=$(basename "$r")
    [ "${b^^}" = PS3_GAME ] && [ -d "$r/USRDIR" ] && { dirname "$r"; return 0; }
    [ "${b^^}" = USRDIR ] && [ "$(basename "$(dirname "$r")")" = PS3_GAME ] && { dirname "$(dirname "$r")"; return 0; }
    # vários discos (uma pasta de ROMs com outros jogos): o do God of War: Ascension primeiro, pelo PARAM.SFO
    local todos; todos=$(find "$r" -mindepth 1 -maxdepth 4 -type d -name PS3_GAME 2>/dev/null | while read -r x; do [ -d "$x/USRDIR" ] && echo "$x"; done)
    p=$(echo "$todos" | while read -r x; do [ -n "$x" ] && grep -aqE 'BCUS98232|BCES0174[12]' "$x/PARAM.SFO" 2>/dev/null && { echo "$x"; break; }; done)
    [ -z "$p" ] && p=$(echo "$todos" | head -1)
    [ -n "$p" ] && { dirname "$p"; return 0; }
    return 1
}
# o arquivo do disco (.iso/.7z/.zip/.rar, > 100 MB) na pasta ou até $2 níveis abaixo: um só, ou com vários a única .iso;
# as partes 2+ de um .rar dividido não contam
arquivo_do_disco() {
    local l; l=$(find "$1" -mindepth 1 -maxdepth $((${2:-3} + 1)) -type f -size +100M \( -iname '*.iso' -o -iname '*.7z' -o -iname '*.zip' -o -iname '*.rar' \) 2>/dev/null |
                 grep -viE '\.part0*([2-9]|[1-9][0-9]+)\.rar$' | grep -v "^$R/")
    [ -z "$l" ] && return 1
    [ "$(echo "$l" | wc -l)" -eq 1 ] && { echo "$l"; return 0; }
    local iso; iso=$(echo "$l" | grep -iE '\.iso$')
    [ -n "$iso" ] && [ "$(echo "$iso" | wc -l)" -eq 1 ] && { echo "$iso"; return 0; }
    return 1
}
# report 1464 (24/11): a versão digital da PSN (NPUA80918 nos EUA; NPEA, NPJA... nas outras regiões) não tem PS3_GAME
# (instalada, a pasta do jogo é a própria NPxx00000, com os arquivos cifrados pela licença da conta) e vem num .pkg com
# o .rap e .edat. O port não a suporta. O id vem do PARAM.SFO da pasta ou de até três níveis abaixo (o RPCS3
# inteiro: dev_hdd0/game/NPUA80918; o do Ascension: NPUA80918 ou o título com "Ascension"), do nome da pasta ou de um .pkg, .rap ou .edat; NPWR é o código de troféus.
versao_digital() {
    local d=${1%/} s id
    if [ -f "$d" ]; then
        case "${d,,}" in *.pkg|*.rap|*.edat) basename "$d" | grep -oE 'NP[A-Z]{2}[0-9]{5}' | grep -v '^NPWR' | head -1 | grep . ; return ;; esac
        return 1
    fi
    [ -d "$d" ] || return 1
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        id=$(grep -aoE 'NP[A-Z]{2}[0-9]{5}' "$s" | grep -v '^NPWR' | head -1)
        [ -n "$id" ] || continue
        if [ "$id" = NPUA80918 ] || grep -aq Ascension "$s"; then echo "$id"; return 0; fi
    done < <(find "$d" -maxdepth 4 -type f -name PARAM.SFO 2>/dev/null | head -16)
    id=$(basename "$d")
    [[ $id =~ ^NP[A-Z]{2}[0-9]{5}$ && $id != NPWR* ]] && { echo "$id"; return 0; }
    id=$(find "$d" -maxdepth 2 -type f \( -iname '*.pkg' -o -iname '*.rap' -o -iname '*.edat' \) -printf '%f\n' 2>/dev/null |
         grep -oE 'NP[A-Z]{2}[0-9]{5}' | grep -v '^NPWR' | sort -u)
    [ -n "$id" ] || return 1
    echo "$id" | grep -qx NPUA80918 && { echo NPUA80918; return 0; }
    echo "$id" | head -1
}
texto_digital() {
    echo "esta é a versão digital da PSN do God of War: Ascension ($1), que o port não suporta: ele funciona só com as versões em disco, a americana (BCUS98232) e as europeias (BCES01741 e BCES01742). Escolha a cópia de um desses discos (a pasta com PS3_GAME ou o arquivo .iso, .7z, .zip ou .rar). | EN: this is the PSN digital version of God of War: Ascension ($1), which the port does not support: it only works with the disc versions, BCUS98232 (USA) and BCES01741 or BCES01742 (Europe). | ES: esta es la versión digital de PSN de God of War: Ascension ($1), que el port no admite: solo funciona con las versiones en disco, BCUS98232 (EE. UU.) y BCES01741 o BCES01742 (Europa)."
}
# a cópia que o próprio gerador extraiu em disco/ ainda serve? (como o Motivo-Extracao do gerar.ps1, report 1689)
livre_em() { df -PB1 "$1" 2>/dev/null | awk 'NR==2 {print $4}'; }
extracao_serve() {   # pasta PS3_GAME
    local id; id=$(grep -aoE 'B[CL][EUAJ][SM][0-9]{5}' "$1/PARAM.SFO" 2>/dev/null | head -1)
    case "$id" in ''|BCUS98232|BCES01741|BCES01742) ;; *) return 1 ;; esac
    local n; for n in ARCHIVES LOCALIZED_ARCHIVES; do
        [ ! -e "$1/USRDIR/$n" ] && [ -f "$1/USRDIR/$n." ] && mv "$1/USRDIR/$n." "$1/USRDIR/$n"
    done
    ( LOG=/dev/null; conferir_arquivos "$1" "${id:-BCUS98232}" ) >/dev/null 2>&1
}
# só para as duas pastas do gerador. O que sai de uma .iso vem em pastas só leitura, e o rm -rf falhava (Permission
# denied): elas ganham escrita antes. Links não são seguidos (se a própria pasta for um link, só ele sai), e com outra pasta
# ou disco montado ali dentro nada é apagado; os arquivos não mudam de permissão
tem_montagem() {   # o --one-file-system não percebe uma pasta do mesmo disco montada ali (mount --bind)
    local p m; p=$(realpath "$1") || return 1
    while read -r _ _ _ _ m _; do m=$(printf '%b' "$m"); case "$m" in "$p"|"$p"/*) return 0 ;; esac; done < /proc/self/mountinfo
    return 1
}
solta_extracao() { find -P "$1" -xdev -type d ! -perm -u=rwx -exec chmod u+rwx {} \; 2>/dev/null; }
apaga_extracao() {
    if [ -L "$1" ]; then rm -f "$1" 2>> "$LOG"
    elif [ -e "$1" ] && tem_montagem "$1"; then falha "há outra pasta ou disco montado dentro de $1; desmonte-o e tente de novo (o gerador não apagou nada)"
    elif [ -e "$1" ]; then solta_extracao "$1"; rm -rf --one-file-system "$1" 2>> "$LOG"
    else return 0; fi || falha "não deu para apagar a extração anterior em $1. Apague essa pasta e tente de novo"
}
achar_disco() {
    local d=${1%/} a pai
    if [ -f "$d" ]; then   # um arquivo: extrai uma vez em disco/ (bsdtar abre iso, 7z, zip e rar)
        local np; np=$(versao_digital "$d") && falha "$(texto_digital "$np")"
        # a extração vai para uma pasta provisória e só vira disco/jogo_extraido inteira: interrompida no meio, a sobra
        # nunca passa por uma cópia pronta. O gerador só apaga estas duas pastas, que são dele: qualquer outro PS3_GAME
        # dentro de disco/ pode ser a única cópia do jogador
        local x=$R/disco t=$R/disco/_extraindo_gerador j=$R/disco/jogo_extraido refazer='' o
        case "$(realpath "$d")" in "$(realpath -m "$t")"/*|"$(realpath -m "$j")"/*) falha "o arquivo escolhido está numa pasta que o gerador apaga e refaz ($j). Mova o arquivo para outra pasta e escolha-o de novo" ;; esac
        { [ -e "$t" ] || [ -L "$t" ]; } && { msg 'a extração anterior parou no meio: apagando a sobra e extraindo de novo'; apaga_extracao "$t"; }
        ACHADO=''
        if o=$(achar_ps3game "$j"); then
            if extracao_serve "$o/PS3_GAME"; then ACHADO=$o
            else refazer=1; msg "a extração que o gerador fez em $o está incompleta, com arquivo ruim ou é de outra versão do jogo; o arquivo escolhido será extraído de novo"; fi
        fi
        if [ -z "$ACHADO" ] && [ -d "$x" ]; then
            while IFS= read -r o; do
                [ -d "$o/USRDIR" ] || continue
                if extracao_serve "$o"; then ACHADO=$(dirname "$o"); break; fi
                msg "a cópia em $o está incompleta, com arquivo ruim ou é de outra versão do jogo; ela fica como está (o gerador não a apaga) e o arquivo escolhido será extraído"
            done < <(find "$x" -mindepth 1 -maxdepth 4 \( -path "$j" -o -path "$t" \) -prune -o -type d -name PS3_GAME -print 2>/dev/null)
        fi
        if [ -n "$ACHADO" ]; then msg "usando a extração já feita em $ACHADO"; return 0; fi
        if [ -z "$ACHADO" ]; then
            command -v bsdtar >/dev/null || falha 'para abrir o arquivo do jogo é preciso o bsdtar (pacote libarchive); ou extraia o arquivo e escolha a pasta'
            # precisa caber; a extração antiga do gerador, ruim, só sai antes se as duas não couberem, apagá-la
            # resolver e o arquivo escolhido abrir e ter o jogo dentro
            mkdir -p "$x"
            local livre precisa=38654705664 tam libera=0
            livre=$(livre_em "$x"); tam=$(( $(stat -L -c %s "$d") * 11 / 10 )); [ "$tam" -gt "$precisa" ] && precisa=$tam
            if [ -n "$livre" ] && [ "$livre" -lt "$precisa" ]; then
                local lista; [ -n "$refazer" ] && lista=$(bsdtar -tf "$d" 2>/dev/null) && grep -qiE '(^|/)PS3_GAME/|\.iso$' <<< "$lista" && libera=$(du -sb "$j" 2>/dev/null | cut -f1)
                [ $((livre + ${libera:-0})) -ge "$precisa" ] || falha "pouco espaço para extrair o disco: $((livre / 1073741824)) GB livres em $x, e o jogo extraído ocupa uns 35 GB"
                msg "sem espaço para as duas: apagando antes a extração ruim em $j"; apaga_extracao "$j"
            fi
            msg "extraindo $d (uns 35 GB; leva alguns minutos)"; mkdir -p "$t"
            if ! bsdtar -xf "$d" -C "$t" >> "$LOG" 2>&1; then
                apaga_extracao "$t"
                case "$d" in *.part1.rar|*.part01.rar|*.r00) falha "$d é a 1a parte de um arquivo dividido: extraia-o com o 7-Zip/unrar numa pasta e escolha a pasta" ;; esac
                falha "falhou a extração de $d: extraia o arquivo numa pasta e escolha a pasta"
            fi
            # um .7z/.zip com a .iso dentro: extrai a .iso também
            if ! achar_ps3game "$t" >/dev/null; then
                local iso; iso=$(find "$t" -type f -iname '*.iso' | head -1)
                [ -n "$iso" ] && { msg "extraindo $(basename "$iso")"; ex bsdtar -xf "$iso" -C "$t"; rm -f "$iso"; }
            fi
            solta_extracao "$t"
            if achar_ps3game "$t" >/dev/null; then
                apaga_extracao "$j"; mv "$t" "$j" || falha "o disco foi extraído, mas não deu para renomear $t para $j"
            else
                np=$(versao_digital "$t"); local eh=$?; apaga_extracao "$t"
                [ $eh -eq 0 ] && falha "$(texto_digital "$np")"
            fi
        fi
        ACHADO=$(achar_ps3game "$j") || falha "não achei PS3_GAME/USRDIR dentro de $d (uma .iso criptografada, como as da Redump, não serve)"
        return 0
    fi
    [ -d "$d" ] || falha "a pasta do jogo $d não existe (foi movida ou renomeada?)"
    ACHADO=$(achar_ps3game "$d") && return 0
    a=$(arquivo_do_disco "$d" 3) && { msg "usando o arquivo do jogo $a"; achar_disco "$a"; return 0; }
    pai=$(dirname "$d")
    # a pasta PS3_UPDATE do disco (a atualização do sistema do PS3) não é o jogo: o disco é a pasta de cima
    if [ "$(basename "$d")" = PS3_UPDATE ] && achar_ps3game "$pai" >/dev/null; then msg 'a pasta escolhida é a PS3_UPDATE do disco; usando o disco da pasta de cima'; ACHADO=$(achar_ps3game "$pai"); return 0; fi
    # só textos (o README que veio com o arquivo): o jogo ou o arquivo dele costuma estar na pasta de cima
    if [ -z "$(find "$d" -mindepth 1 -maxdepth 1 ! -iregex '.*\.\(txt\|nfo\|url\|diz\|sfv\|md5\|jpg\|png\|ini\)' | head -1)" ]; then
        achar_ps3game "$pai" >/dev/null && { msg 'a pasta escolhida só tem textos (README); usando o jogo da pasta de cima'; ACHADO=$(achar_ps3game "$pai"); return 0; }
        a=$(arquivo_do_disco "$pai" 0) && { msg "a pasta escolhida só tem textos (README); usando o arquivo $a"; achar_disco "$a"; return 0; }
    fi
    local partes; partes=$(find "$d" -maxdepth 4 -type f \( -iname '*.part1.rar' -o -iname '*.part01.rar' -o -iname '*.r00' \) | head -1)
    local np; np=$(versao_digital "$d") && falha "$(texto_digital "$np")"
    [ -n "$partes" ] && falha "lá dentro há um arquivo dividido em partes ($(basename "$partes")): extraia-o com o 7-Zip/unrar numa pasta e escolha essa pasta"
    # report 1639 (13/12): pasta que não dá para ler (permissão) não pode parecer vazia
    local dentro erro
    if ! erro=$(ls -A "$d" 2>&1 >/dev/null) || [ -n "$erro" ]; then
        dentro="nada que eu consiga ler: o sistema negou a leitura dessa pasta (${erro:-sem permissão}). Confira as permissões dela ou copie o jogo para outra pasta"
    else
        dentro=$(ls -A "$d" | head -6 | tr '\n' ',' | sed 's/,$//; s/,/, /g'); dentro=${dentro:-nada, a pasta está vazia}
    fi
    falha "não achei o jogo (PS3_GAME com USRDIR) em $d (dentro dela há: $dentro). Escolha o arquivo do jogo (.iso, .7z, .zip ou .rar) ou a pasta onde ele foi extraído."
}
# um valor do PARAM.SFO (sfo <arquivo> <chave>); sai 1 sem o arquivo ou sem a chave
sfo() {
    python3 - "$1" "$2" 2>/dev/null <<'PYSFO'
import struct, sys
b = open(sys.argv[1], 'rb').read()
if b[:4] != b'\0PSF': sys.exit(1)
chaves, dados, n = struct.unpack_from('<III', b, 8)
for i in range(n):
    ko, fmt, tam, _, do = struct.unpack_from('<HHIII', b, 20 + 16 * i)
    if b[chaves + ko:b.index(b'\0', chaves + ko)].decode() == sys.argv[2]:
        v = b[dados + do:dados + do + tam]
        print(struct.unpack_from('<I', v)[0] if fmt == 0x404 else v.rstrip(b'\0').decode('utf-8', 'replace'))
        sys.exit(0)
sys.exit(1)
PYSFO
}
# Report 1541 (29/11): no Linux o update escolhido no launcher ia direto para o pkg.exe; um jogador escolheu ali a pasta
# do disco e a geração parou com FileNotFoundError. Agora vale o mesmo do gerar.ps1 (Motivo-Update e Achar-Update): serve
# o .pkg, a pasta do update instalado e as pastas em volta onde o RPCS3 o guarda (dev_hdd0/game/<id>), ou um arquivo de
# dentro dela; o que não serve vira aviso, e o gerador baixa o update 1.04 oficial, como no Automático.
# motivo_update <pasta> <id>: por que a pasta não é o update 1.04 da versão do disco (vazio se for)
motivo_update() {
    local p=$1 t=$2 id cat ver
    if [ ! -f "$p/PARAM.SFO" ]; then
        [ -d "$p/PS3_GAME" ] && { echo 'é a pasta do disco, não a do update'; return; }
        echo 'a pasta não tem o update (PARAM.SFO e USRDIR/GOWA.SELF)'; return
    fi
    id=$(sfo "$p/PARAM.SFO" TITLE_ID); cat=$(sfo "$p/PARAM.SFO" CATEGORY); ver=$(sfo "$p/PARAM.SFO" APP_VER)
    [ "$id" = "$t" ] || { echo "é de outra versão ou de outro jogo (${id:-sem TITLE_ID}); o disco é o $t"; return; }
    [ "$cat" = GD ] || { echo 'é o disco, não o update'; return; }
    [ "$ver" = 01.04 ] || { echo "é a versão $ver; o port precisa da 01.04"; return; }
    [ -f "$p/USRDIR/GOWA.SELF" ] || echo 'falta o USRDIR/GOWA.SELF'
}
# achar_update <escolhido> <id>: UPD_PKG (o .pkg, conferido depois de extraído) ou UPD_PASTA; senão UPD_MOTIVO
achar_update() {
    local p=$1 t=$2 c m
    UPD_PKG=''; UPD_PASTA=''; UPD_MOTIVO=''
    if [ -f "$p" ]; then
        case "${p,,}" in *.pkg) UPD_PKG=$p; return ;; esac
        p=$(dirname "$p")
    fi
    [ -d "$p" ] || { UPD_MOTIVO='não existe mais'; return; }
    for c in "$p" "$p/$t" "$p/game/$t" "$p/dev_hdd0/game/$t" "$(dirname "$p")"; do
        [ -d "$c" ] || continue
        m=$(motivo_update "$c" "$t")
        [ -z "$m" ] && { UPD_PASTA=$c; return; }
        [ -z "$UPD_MOTIVO" ] && UPD_MOTIVO=$m
    done
    # um .pkg do jogo solto na pasta, o do 1.04 antes
    c=$(find "$p" -maxdepth 1 -type f -iname "*$t*.pkg" 2>/dev/null | awk '{print ($0 ~ /0104|1\.04/ ? 0 : 1) "\t" $0}' | sort | head -1 | cut -f2-)
    [ -n "$c" ] && UPD_PKG=$c
}
update_nao_serve() {
    msg "o update escolhido ($UPDATE) não serve: $1. Baixando o update 1.04 oficial no lugar dele (no launcher, deixe o update em Automático para não ver este aviso)"
}
# os arquivos do disco contra a lista da versão (dados/disco_<id>.tsv: nome e tamanho), e os 4 primeiros bytes de cada
# .PSARC, como o gerar.ps1 e o próprio jogo ao abrir: uma cópia ruim para aqui, antes de traduzir e compilar. O
# TPPS.PSARC do disco fica de fora (report 1677): é um pacote vazio de 121 bytes, e o jogo abre o do update 1.04.
# O wine não liga para maiúsculas nos nomes; a busca aqui também não
conferir_arquivos() {   # pasta PS3_GAME, título
    local pg=$1 lista=$R/dados/disco_${2,,}.tsv nome tam f t ruins='' n=0
    [ -f "$lista" ] || return 0
    while IFS=$'\t' read -r nome tam; do
        tam=${tam%$'\r'}
        [ -n "$nome" ] && [ -n "$tam" ] && [ "$nome" != USRDIR/TPPS.PSARC ] || continue
        f=$pg/$nome
        [ -f "$f" ] || { f=$(cd "$pg" && find -L . -maxdepth 4 -type f -ipath "./$nome" 2>/dev/null | head -1); f=${f:+$pg/$f}; }
        if [ -z "$f" ]; then t='falta'
        elif [ "$(stat -L -c %s "$f")" != "$tam" ]; then t="$(stat -L -c %s "$f") bytes, devia ter $tam"
        elif [[ $nome == *.PSARC ]] && [ "$(head -c 4 "$f" | tr -d '\0')" != PSAR ]; then t='conteúdo errado'
        else continue; fi
        n=$((n + 1)); [ $n -le 6 ] && ruins="$ruins; $nome ($t)"
    done < "$lista"
    # a versão reduzida que circula (reports 1026-1045): copiar de novo não resolve
    if [ $n -gt 0 ] && [ "$(stat -L -c %s "$pg/USRDIR/GAME.PSARC" 2>/dev/null)" = 4801906 ]; then
        falha "a sua cópia do jogo é uma versão reduzida (sem os idiomas, o multiplayer e os extras, e com o GAME.PSARC modificado), e o port precisa do disco completo: $n arquivo(s) faltando ou diferentes. Copiar de novo a mesma versão não resolve: use uma cópia completa do disco (BCUS98232, BCES01741 ou BCES01742) e, no launcher, clique em \"Escolher o disco de novo\"."
    fi
    [ $n -eq 0 ] || falha "a sua cópia do jogo está incompleta: $n arquivo(s) do disco faltando, cortados ou com o conteúdo errado: ${ruins#; }$([ $n -gt 6 ] && echo '; ...'). Sem eles o jogo abre e fecha sozinho. Extraia ou copie o jogo de novo (confira o espaço livre) e, no launcher, clique em \"Escolher o disco de novo\"."
}
jogo() {
    [ -n "$DISCO" ] || falha 'falta --disco (a pasta com PS3_GAME, ou o .iso/.7z/.zip/.rar do jogo)'
    ACHADO=''; achar_disco "$DISCO"; local d=$ACHADO
    [ -d "$d/PS3_GAME/USRDIR" ] || falha "não achei PS3_GAME/USRDIR em $d"
    # 18/11: o port aceita a versão americana (BCUS98232) e as europeias (BCES01741 e BCES01742). O executável é o
    # mesmo nas três; mudam os dados do disco e os do update 1.04, então cada disco usa o update dele (os mesmos
    # endereços e SHA-1 do gerar.ps1). Sem PARAM.SFO legível, vale a americana.
    local id; id=$(grep -aoE 'B[CL][EUAJ][SM][0-9]{5}' "$d/PS3_GAME/PARAM.SFO" 2>/dev/null | head -1)
    if [ -z "$id" ]; then   # um PS3_GAME com o TITLE_ID da PSN (report 1464)
        local np; np=$(grep -aoE 'NP[A-Z]{2}[0-9]{5}' "$d/PS3_GAME/PARAM.SFO" 2>/dev/null | grep -v '^NPWR' | head -1)
        [ -n "$np" ] && falha "$(texto_digital "$np")"
    fi
    local titulo=BCUS98232
    case "$id" in
        ''|BCUS98232) ;;
        BCES01741)
            titulo=$id
            UPDATE_URL='http://b0.ww.np.dl.playstation.net/tppkg/np/BCES01741/BCES01741_T79/bf4bc83dffc6af5e/EP9000-BCES01741_00-GOWABDPATCH00001-A0104-V0100-PE.pkg'
            UPDATE_SHA1=cc51f216ed9f7c6feb69964c0645b7890a045418 ;;
        BCES01742)
            titulo=$id
            UPDATE_URL='http://b0.ww.np.dl.playstation.net/tppkg/np/BCES01742/BCES01742_T77/5460f89ef2e9a406/EP9000-BCES01742_00-GOWABDPATCH00001-A0104-V0100-PE.pkg'
            UPDATE_SHA1=0f458704282da0fc2db9ca6ccfda5cb13383a6f2 ;;
        *) falha "este disco é de outra versão do God of War: Ascension ($id). O port funciona com a versão americana (BCUS98232) e com as europeias (BCES01741 e BCES01742)." ;;
    esac
    [ "$titulo" != BCUS98232 ] && msg "disco: versão europeia ($titulo); o update 1.04 é o dela"
    # report 1365: uma cópia criptografada (as .iso da Redump) tem os nomes e tamanhos certos, mas o conteúdo cifrado;
    # todo .PSARC começa com "PSAR"
    local pk; for pk in GAME.PSARC SHELL.PSARC; do
        [ -f "$d/PS3_GAME/USRDIR/$pk" ] || continue
        [ "$(head -c 4 "$d/PS3_GAME/USRDIR/$pk")" = PSAR ] || falha "a sua cópia do jogo está criptografada ($pk não começa como um pacote do jogo; é o caso das .iso da Redump). O port precisa de uma cópia decriptada: a pasta com PS3_GAME tirada do seu PS3 ou do RPCS3, ou uma .iso decriptada."
    done
    # numa cópia europeia extraída de um .7z, ARCHIVES e LOCALIZED_ARCHIVES vieram com um ponto no fim do nome
    local n; for n in ARCHIVES LOCALIZED_ARCHIVES; do
        [ ! -e "$d/PS3_GAME/USRDIR/$n" ] && [ -f "$d/PS3_GAME/USRDIR/$n." ] && mv "$d/PS3_GAME/USRDIR/$n." "$d/PS3_GAME/USRDIR/$n" && msg "$n estava com um ponto no fim do nome: renomeado"
    done
    conferir_arquivos "$d/PS3_GAME" "$titulo"
    msg "disco: $d"
    mkdir -p "$R/vfs"
    rm -f "$R/vfs/PS3_GAME"; [ -e "$R/vfs/PS3_GAME" ] && mv "$R/vfs/PS3_GAME" "$R/vfs/PS3_GAME.antigo-$(date +%Y%m%d%H%M%S)"
    ln -s "$(cd "$d/PS3_GAME" && pwd)" "$R/vfs/PS3_GAME"   # o vfs do jogo vê o disco sem copiar 34 GB
    local pkg='' upd='' m t=$R/out/update_pkg
    if [ -n "$UPDATE" ] && [ "$UPDATE" != auto ]; then
        achar_update "$UPDATE" "$titulo"
        if [ -n "$UPD_PKG" ]; then pkg=$UPD_PKG
        elif [ -n "$UPD_PASTA" ]; then upd=$UPD_PASTA; msg "update: $upd"
        else update_nao_serve "$UPD_MOTIVO"; fi
    fi
    if [ -z "$upd" ] && [ -n "$pkg" ]; then
        rm -rf "$t"; eng pkg.exe "$pkg" "$t"
        upd=$(find "$t" -name PARAM.SFO | head -1); upd=${upd:+$(dirname "$upd")}
        m=$(motivo_update "${upd:-$t}" "$titulo")
        if [ -n "$m" ]; then update_nao_serve "o .pkg $m"; upd=''; else msg "update: $pkg"; fi
    fi
    if [ -z "$upd" ]; then
        pkg=$R/dl/${titulo}_update_1.04.pkg
        if [ "$(sha1sum "$pkg" 2>/dev/null | cut -d' ' -f1)" != "$UPDATE_SHA1" ]; then
            msg 'baixando o update 1.04 oficial do servidor da PlayStation (235 MB)'
            # reports 1314/1315: se o http falha (403 em algumas redes), o mesmo arquivo por https; o certificado desse
            # servidor não é conferido (-k), quem garante o arquivo é o SHA-1 logo abaixo
            baixar "$UPDATE_URL" "$pkg" || { msg 'o endereço http do update falhou; tentando por https'; rm -f "$pkg"; curl -k -L --fail --retry 3 -o "$pkg" "${UPDATE_URL/http:/https:}" >> "$LOG" 2>&1; } ||
                falha "o update 1.04 não baixou; baixe pelo navegador ($UPDATE_URL) e passe --update <arquivo>"
            [ "$(sha1sum "$pkg" | cut -d' ' -f1)" = "$UPDATE_SHA1" ] || { rm -f "$pkg"; falha 'o update baixado não confere (SHA-1)'; }
        fi
        rm -rf "$t"; eng pkg.exe "$pkg" "$t"
        upd=$(dirname "$(find "$t" -name PARAM.SFO | head -1)")
    fi
    [ -f "$upd/USRDIR/GOWA.SELF" ] || falha "não achei USRDIR/GOWA.SELF no update ($upd)"
    grep -aq "$titulo" "$upd/PARAM.SFO" || falha "o update escolhido não é o da versão do disco ($titulo)"
    mkdir -p "$R/vfs/game/$titulo"; cp -r "$upd/." "$R/vfs/game/$titulo/"
    mkdir -p "$R/jogo"; cp "$upd/USRDIR/EBOOT.BIN" "$upd/USRDIR/GOWA.SELF" "$R/jogo/"
    local ch=$R/dl/rpcs3_chaves
    ex "$PY" "$R/scripts/gpl/unself.py" "$R/jogo/EBOOT.BIN" "$R/jogo/EBOOT.elf" --vault "$ch" --baixar
    ex "$PY" "$R/scripts/gpl/unself.py" "$R/jogo/GOWA.SELF" "$R/jogo/GOWA.elf" --vault "$ch" --klic-de "$R/jogo/EBOOT.elf"
    confere "$SHA_GOWA" "$R/jogo/GOWA.elf" || falha 'GOWA.elf diferente do esperado: o port só serve para o update 1.04 das versões BCUS98232, BCES01741 e BCES01742'
}
# o vfs/PS3_GAME é um link para a pasta do disco: se ela mudou de lugar (report 1668: a pasta pessoal mudou de nome), o
# link fica quebrado e o jogo não acha o disco; a etapa liga de novo
if [ -f "$OUT/2_jogo.ok" ] && [ ! -d "$R/vfs/PS3_GAME/USRDIR" ]; then
    msg "2_jogo: a pasta do disco ligada antes não existe mais ($(readlink "$R/vfs/PS3_GAME" 2>/dev/null)); ligando de novo"
    rm -f "$OUT/2_jogo.ok"
fi
etapa 2_jogo jogo

# ---------------------------------------------------------------------------- firmware (libsre por LLE)
# report 1394: baixa o PS3UPDAT.PUP oficial pela lista de atualização de uma região; a que recusar passa para a próxima
pup_oficial() {
    local reg url lista=$R/dl/ps3-updatelist.txt
    for reg in $PUP_REGIOES; do
        rm -f "$lista"   # o baixar retoma no arquivo que existe: a lista de outra região ficaria no lugar
        if baixar "http://f${reg}01.ps3.update.playstation.net/update/ps3/list/$reg/ps3-updatelist.txt" "$lista"; then
            url=$(grep -o 'CDN=[^;[:space:]]*/PS3UPDAT\.PUP' "$lista" | head -1 | cut -d= -f2)
            if [ -n "$url" ]; then
                msg "baixando o firmware oficial do PS3 (~200 MB) de $url"
                baixar "$url" "$1" && return 0
            fi
        fi
        rm -f "$1"; msg "o servidor de atualização do PS3 ($reg) não serviu; tentando outra região"
    done
    falha 'o servidor de atualização do PS3 não deixou baixar o firmware (report 1394): baixe o PS3UPDAT.PUP pelo navegador, no site da PlayStation, e passe com --firmware <arquivo>'
}
firmware() {
    local fw=$R/fw lle=$R/fw/lle ch=$R/dl/rpcs3_chaves pup=$FIRMWARE
    mkdir -p "$lle"
    if [ -z "$pup" ]; then
        pup=$R/dl/PS3UPDAT.PUP
        if [ ! -f "$pup" ]; then
            pup_oficial "$pup"
        fi
    fi
    # report 1398: um PUP que ficou de um download que não terminou (o baixar retoma no próprio arquivo) e não serve é
    # apagado e baixado de novo, uma vez
    if ! "$PY" "$R/scripts/gpl/pup_libsre.py" "$pup" "$fw/libsre.sprx" --vault "$ch" --baixar >> "$LOG" 2>&1; then
        [ -z "$FIRMWARE" ] || falha "o firmware $pup não serviu (veja $LOG)"
        msg "o PS3UPDAT.PUP baixado antes não serviu; baixando de novo"; rm -f "$pup"
        pup_oficial "$pup"
        ex "$PY" "$R/scripts/gpl/pup_libsre.py" "$pup" "$fw/libsre.sprx" --vault "$ch" --baixar
    fi
    ex "$PY" "$R/scripts/gpl/unself.py" "$fw/libsre.sprx" "$fw/libsre.prx" --vault "$ch" --baixar
    confere "$SHA_LIBSRE" "$fw/libsre.prx" || falha 'libsre.prx diferente do esperado'
    eng ppu_prx.exe "$fw/libsre.prx" --base 0x30000000 --output "$lle"
    eng ppu_prx.exe "$fw/libsre.prx" --symbol libsre --out "$lle/libsre_exports.c" --json "$lle/libsre_exports_c.json"
    ex "$PY" "$R/scripts/libsre_stubs_json.py" "$lle/libsre_imports.json" "$lle/libsre_hle_stubs.json"
    eng ppu_traduz.exe "$lle/libsre_image.bin" --raw --base 0x30000000 --toc 0x30039AB0 --code-end 0x3001DB18 --symbol-prefix libsre_ --functions "$lle/libsre_functions.json" --hle-stubs "$lle/libsre_hle_stubs.json" -o "$lle/recomp"
    mkdir -p "$R/port/lle_libsre"
    cp "$lle/recomp/ppu_recomp_000.cpp" "$R/port/lle_libsre/libsre_recomp.cpp"
    cp "$lle/recomp/ppu_recomp.h" "$lle/libsre_exports.c" "$R/port/lle_libsre/"
}
etapa 3_firmware firmware

# ---------------------------------------------------------------------------- PPU
ppu() {
    local o=$R/out
    eng ppu_carrega.exe "$R/jogo/GOWA.elf" -o "$o"
    eng ppu_traduz.exe "$R/jogo/GOWA.elf" --functions "$o/GOWA.functions.json" --hle-stubs "$o/GOWA.imports.json" --code-end 0x661C14 --chunks 48 --insn-hooks "$R/dados/ganchos_ppu.json" --output "$R/port/recompiled" -j "$JOBS"
    eng ppu_nids.exe --all --out "$R/port/recompiled/ppu_hle_nids.cpp"
    cd "$R"
    ex "$PY" scripts/ppu_preambulo.py
    ex "$PY" scripts/ppu_restrict.py aplicar
    ex "$PY" scripts/remendos_ppu.py aplicar
    ex "$PY" scripts/sonda.py por func_001C05A4 loc_0039C710 loc_00415914 func_00415120
    ex "$PY" scripts/gerar_imports_inc.py
    md5_ppu > "$R/port/recompiled/lifter_md5.txt"
}
# a tradução do PPU é refeita quando muda o que a gera (o tradutor no pacote da engine, o preâmbulo ou os remendos;
# 11/11: o remendo do Ouroboros só chega a quem já gerou traduzindo de novo), como no gerar.ps1; sem marca, também refaz
# 14/11: os ganchos das opções e trapaças (dados/ganchos_ppu.json) também, como no gerar.ps1
md5_ppu() { { tradutor_id "$R/engine"; cat "$R/port/ppu_recomp_preambulo.h" "$R/scripts/remendos_ppu.py" "$R/dados/ganchos_ppu.json" 2>/dev/null; } | md5sum | cut -d' ' -f1; }
if [ -f "$OUT/4_ppu.ok" ] && [ "$(cat "$R/port/recompiled/lifter_md5.txt" 2>/dev/null)" != "$(md5_ppu)" ]; then
    msg "4_ppu: o tradutor do PPU ou os remendos mudaram nesta atualização; traduzindo de novo"
    rm -f "$OUT/4_ppu.ok" "$OUT/6_compilar.ok" "$OUT/7_jogar.ok"
fi
etapa 4_ppu ppu

# ---------------------------------------------------------------------------- SPU
spu() {
    cd "$R"
    find port/spu -mindepth 1 -maxdepth 1 ! -name gowanat_tspm -exec rm -rf {} + 2>/dev/null
    local sw=$R/out/spu_workloads
    eng spu_workloads.exe --input "$R/jogo/GOWA.elf" --input "$R/fw/libsre.prx" --lifted "$sw" --out "$sw/spu_workloads.c" --constructor --allow-partial
    mkdir -p port/spu; cp -r "$sw/." port/spu/
    local s=scripts
    ex "$PY" $s/lift_gowa_jobmods.py
    ex "$PY" $s/lift_gowa_pm.py
    ex "$PY" $s/lift_gowa_tspm.py
    ex "$PY" $s/lift_gowa_syssrv.py
    ex "$PY" $s/lift_gowa_plugins.py "$R/dados/plugins_getcode_edge_cap16.txt"
    ex "$PY" $s/lift_gowa_plugins.py "$R/dados/plugins_getcode_w11.txt" --wids 11 --naofolha --inc "$R/port/gowa_plugins_w11.inc" --tabela g_gowa_plugin_fns_w11
    local hot=$R/port/gowa_jobmods_hot.inc
    printf '/* GERADO por gerar.sh + scripts/folhas_spu.py: funções folha seguras dos módulos de job\n * que ficam interpretados (GOWA_JOBLIFT_HOT). va, LS, bytes da função. */\nstatic const struct { uint32_t va, ls, len; } g_gowa_hot[] = {\n' > "$hot"
    ex "$PY" $s/folhas_spu.py "$R/port/spu/gowajm_006FC080/spu_recomp.c" gowajm_006FC080_ --inc 6FC080 "$hot"
    printf '};\n' >> "$hot"
    ex "$PY" $s/spu_num_remap.py aplicar     # obrigatório (GOWA_SPU_NUM_REMAP=3 no boot)
    ex "$PY" $s/guarda_avx512.py aplicar
    ex "$PY" $s/otimizar.py
    md5_spu > "$R/port/spu/spu_md5.txt"
}
# 12/11: a tradução das SPUs é refeita quando mudam os scripts dela, os dados (listas de plugins) ou o tradutor, como
# o Md5-Spu do gerar.ps1; sem marca, também refaz
md5_spu() {
    { tradutor_id "$R/engine"
      for f in $(ls "$R"/scripts/*.py "$R"/scripts_edge/*.py "$R"/dados/*.txt 2>/dev/null | sort); do
          echo "${f#$R} $(md5sum < "$f" | cut -d' ' -f1)"; done; } | md5sum | cut -d' ' -f1
}
if [ -f "$OUT/5_spu.ok" ] && [ "$(cat "$R/port/spu/spu_md5.txt" 2>/dev/null)" != "$(md5_spu)" ]; then
    msg "5_spu: a tradução das SPUs mudou nesta atualização; traduzindo de novo"
    rm -f "$OUT/5_spu.ok" "$OUT/6_compilar.ok" "$OUT/7_jogar.ok"
fi
etapa 5_spu spu

# ---------------------------------------------------------------------------- compilar (portátil: AVX2, para-zero)
# apaga o estado do CMake e do ninja e os objetos (CMakeFiles) de uma pasta de build; o resto dela (gowa.exe, opções) fica
limpa_cmake() { rm -rf "$1/CMakeCache.txt" "$1/CMakeFiles" "$1/build.ninja" "$1/.ninja_deps" "$1/.ninja_log" "$1/cmake_install.cmake"; }
compilar() {
    # 12/11: a tabela de NIDs do HLE é do runtime (não da tradução): refeita aqui, como no gerar.ps1
    eng ppu_nids.exe --all --out "$R/port/recompiled/ppu_hle_nids.cpp"
    export FFMPEG_DIR=$R/dl/ffmpeg9/$FFMPEG_NOME GOWA_PY_EXE=$PY GOWA_JOBS=$JOBS
    local b=$R/port/build_v3rz antigo l0 fim
    # report 1454 (o 1063 do gerar.ps1): a pasta do port mudou de lugar (/mnt/... -> ~/Downloads/...) e a configuração
    # do CMake da build ainda apontava para o lugar antigo (VerifyGlobs.cmake "Not a file"). Build configurada em outra
    # pasta (pelo caminho real: um link para a mesma pasta não conta) compila do zero aqui; o gowa.exe, as opções e o
    # resto da pasta ficam
    antigo=$(sed -n 's/^CMAKE_CACHEFILE_DIR:INTERNAL=//p' "$b/CMakeCache.txt" 2>/dev/null | head -1)
    if [ -n "$antigo" ] && [ "$(realpath -m "$antigo")" != "$(realpath -m "$b")" ]; then
        msg "a compilação anterior foi feita em outra pasta ($antigo): compilando do zero aqui"
        limpa_cmake "$b"
    fi
    # a build configurada com as ferramentas de outra pasta (report 1668: a pasta pessoal mudou de nome e o port não)
    antigo=$(sed -n 's/^CMAKE_MAKE_PROGRAM:[A-Z]*=//p' "$b/CMakeCache.txt" 2>/dev/null | head -1)
    if [ -n "$antigo" ] && [ "$antigo" != "$F/ninja" ] && [ ! -x "$antigo" ]; then
        msg "a compilação anterior usava ferramentas que não existem mais ($antigo): compilando do zero"
        limpa_cmake "$b"
    fi
    # pelo bash: o zip do port pode chegar sem a permissão de execução. Uma configuração do CMake estragada (compilação
    # interrompida: VerifyGlobs.cmake ausente, "rebuilding 'build.ninja': subcommand failed") é limpa e refeita uma vez,
    # como no gerar.ps1; outro erro sai como no ex (as últimas linhas vão para o report)
    echo "> bash $R/scripts/linux/build_linux.sh x86-64-v3 rz" >> "$LOG"
    l0=$(wc -l < "$LOG")
    if ! bash "$R/scripts/linux/build_linux.sh" x86-64-v3 rz >> "$LOG" 2>&1; then
        fim=$(tail -n +$((l0 + 1)) "$LOG" | grep -av "^\s*$")
        if ! echo "$fim" | grep -q "VerifyGlobs.cmake\|rebuilding 'build.ninja'\|rebuilding build.ninja"; then
            echo "$fim" | tail -12 | sed "s/^/[gerar]   /"
            falha "bash falhou (veja $LOG)"
        fi
        msg 'a configuração da compilação anterior estava estragada: configurando de novo'
        limpa_cmake "$b"
        ex bash "$R/scripts/linux/build_linux.sh" x86-64-v3 rz
    fi
    [ -f "$R/port/build_v3rz/gowa.exe" ] || falha 'o gowa.exe não foi gerado (veja o log)'
}
# 16/11: uma atualização que só muda os fontes do port (mesma engine) não refazia a compilação (a etapa estava marcada):
# o MD5 dos fontes do port fica anotado; mudou, compila de novo (o ninja só refaz o que mudou). Sem anotação (primeira
# vez com este gerador), só anota.
fontes_port_md5() {
    ( cd "$R" && find port -maxdepth 1 -type f \( -name '*.cpp' -o -name '*.c' -o -name '*.h' -o -name CMakeLists.txt \) -print0;
      [ -d "$R/port/edge" ] && cd "$R" && find port/edge -type f \( -name '*.cpp' -o -name '*.c' -o -name '*.h' \) -print0 ) |
        sort -z | ( cd "$R" && xargs -0 md5sum 2>/dev/null ) | md5sum | cut -c1-32
}
MARCA_FONTES="$OUT/port_fontes.md5"
if [ -f "$OUT/6_compilar.ok" ] && [ -f "$MARCA_FONTES" ] && [ "$(cat "$MARCA_FONTES")" != "$(fontes_port_md5)" ]; then
    msg 'os fontes do port mudaram desde a última compilação: compilando de novo'
    rm -f "$OUT/6_compilar.ok" "$OUT/7_jogar.ok"
fi
etapa 6_compilar compilar
fontes_port_md5 > "$MARCA_FONTES"
# o mesmo port/build.txt do gerar.ps1 (o launcher manda nos reports qual build o jogador usa): no Linux é sempre a
# portátil (AVX2), a que roda pelo Proton
printf 'escolhida=portatil\nusada=portatil\npasta=build_v3rz\nexe=port/build_v3rz/gowa.exe\nmotivo=Linux (%s, Proton %s): build portátil (AVX2)\n' \
    "$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")" "$(basename "$(dirname "$(dirname "$(dirname "$WINE")")")")" > "$R/port/build.txt"
msg "versão da build: portátil (AVX2), pelo Proton"

# ---------------------------------------------------------------------------- jogar (pelo Proton)
jogar() {
    local b=$R/port/build_v3rz
    if [ -z "${OTX_WINE:-}" ] && ! wine_do_proton "$WINE"; then
        falha "o jogo precisa de um Proton (ele traz o vkd3d-proton, o D3D12 que a engine usa) e só achei o wine do sistema ($WINE). Instale na Steam o \"Proton Experimental\" ou o GE-Proton (no CachyOS também serve o pacote proton-cachyos), abra a Steam uma vez e gere de novo. (Quem já tem um wine com o vkd3d-proton pode apontar OTX_WINE para ele.)"
    fi
    cp "$R/dl/ffmpeg9/$FFMPEG_NOME/bin/"*.dll "$b/"
    # o compilador de shaders do wine (vkd3d) falha em alguns shaders do jogo; o da Microsoft (redistribuível) vai
    # junto da engine quando houver: engine/bin/d3dcompiler_47.dll
    [ -f "$R/engine/bin/d3dcompiler_47.dll" ] && cp "$R/engine/bin/d3dcompiler_47.dll" "$b/"
    cat > "$R/jogar.sh" <<EOF
#!/bin/bash
# Gerado pelo scripts/linux/gerar.sh: roda o gowa.exe pelo Proton/wine. Variáveis opcionais: GOWA_FLIP_HZ, GOWA_RES_SCALE.
# O prefixo é criado uma vez pelo script do Proton (que instala o vkd3d-proton e o DXVK); o jogo roda pelo wine
# dele com esse prefixo (pelo script do Proton a saída do jogo se perde).
R=\$(cd "\$(dirname "\$0")" && pwd)
W=\${OTX_WINE:-$WINE}
P=\$(dirname "\$(dirname "\$(dirname "\$W")")")/proton
z() { echo "Z:\$(echo "\$1" | tr / '\\\\')"; }
export STEAM_COMPAT_DATA_PATH=\${GOWA_COMPAT:-\$R/out/proton} STEAM_COMPAT_CLIENT_INSTALL_PATH=\${STEAM_COMPAT_CLIENT_INSTALL_PATH:-\$HOME/.local/share/Steam}
mkdir -p "\$STEAM_COMPAT_DATA_PATH"
# o prefixo de novo pelo script do Proton quando ele muda (o Proton Experimental se atualiza na mesma pasta): é o script
# que atualiza o vkd3d-proton e o DXVK do prefixo, e o jogo roda direto pelo wine
V=\$(cat "\$(dirname "\$P")/version" 2>/dev/null)
if [ -x "\$P" ] && { [ ! -d "\$STEAM_COMPAT_DATA_PATH/pfx/drive_c" ] || [ "\$(cat "\$STEAM_COMPAT_DATA_PATH/otx_proton" 2>/dev/null)" != "\$V" ]; }; then
    "\$P" run cmd.exe /c exit >/dev/null 2>&1 && printf '%s\n' "\$V" > "\$STEAM_COMPAT_DATA_PATH/otx_proton"
fi
if [ -d "\$STEAM_COMPAT_DATA_PATH/pfx/drive_c" ]; then export WINEPREFIX=\$STEAM_COMPAT_DATA_PATH/pfx; else export WINEPREFIX=\$R/out/wineprefix; fi
export WINEDEBUG=-all WINEDLLOVERRIDES="d3d12,d3d12core,dxgi=n,b;d3dcompiler_47=n"
export PS3_VFS_ROOT=\$(z "\$R/vfs") PS3_LIBSRE_IMAGE=\$(z "\$R/fw/lle/libsre_image.bin")
export PS3_SAVE_ROOT=\${PS3_SAVE_ROOT:-\$(z "\$R/saves")} GOWA_CACHE_DIR=\${GOWA_CACHE_DIR:-\$(z "\$R/cache")}
mkdir -p "\$R/saves" "\$R/cache" "\$R/out"
# report 1620 (09/12): no modo jogo do Steam Deck (gamescope) a tela ficava preta com o jogo rodando. A tela cheia
# do jogo põe uma janela preta do tamanho do monitor atrás da dele (as faixas), e o gamescope mostra essa janela no
# lugar do jogo. O gamescope já ajusta a janela à tela: dentro dele o jogo fica sempre em janela (vale também para a
# opção do launcher, que chega pelo ambiente ou pelo gowa_opcoes.txt)
if [ -n "\${GAMESCOPE_WAYLAND_DISPLAY:-}" ] || [ "\${XDG_CURRENT_DESKTOP:-}" = gamescope ]; then export GOWA_TELA_CHEIA=0; fi
# idioma: o wine informa ao jogo o idioma do LANG do processo, que muda conforme quem abre o jogo (modo jogo da Steam,
# launcher, terminal) -- e o jogo grava no save o idioma que recebeu. Sem PS3_IDIOMA escolhido (no ambiente ou no
# gowa_opcoes.txt do launcher; "auto" não conta), decide aqui: no SteamOS, o idioma da Steam; fora dele, o
# LC_ALL/LC_MESSAGES/LANG e, se vazios, o da Steam. Alemão, italiano, holandês, russo, polonês e turco só contam quando
# o disco do jogador traz o pacote deles (o europeu traz quase todos; o americano, nenhum)
idioma_do_disco() { if [ -f "\$R/vfs/PS3_GAME/USRDIR/\$2.PSARC" ]; then echo "\$1"; fi; }
idioma_de() {
    case "\$1" in
        pt*|brazilian|portuguese) echo pt-br ;; fr*|french) echo fr ;; es*|spanish|latam) echo es ;; en*|english) echo en ;;
        de*|german) idioma_do_disco de GERMAN ;; it*|italian) idioma_do_disco it ITALIAN ;; nl*|dutch) idioma_do_disco nl DUTCH ;;
        ru*|russian) idioma_do_disco ru RUSSIAN ;; pl*|polish) idioma_do_disco pl POLISH ;; tr*|turkish) idioma_do_disco tr TURKISH ;;
    esac
}
idioma_steam() { sed -n 's/.*"language"[[:space:]]*"\([a-z]*\)".*/\1/p' "\$HOME/.steam/registry.vdf" 2>/dev/null | head -1; }
OP=("\$R/port/build_v3rz/gowa_opcoes.txt" "\$R/port/gowa_opcoes.txt" "\$R/gowa_opcoes.txt")
if { [ -z "\${PS3_IDIOMA:-}" ] || [ "\$PS3_IDIOMA" = auto ]; } && ! grep -hs '^PS3_IDIOMA=' "\${OP[@]}" | tr -d '\r' | grep -qvE '=(auto)?\$'; then
    L=\${LC_ALL:-\${LC_MESSAGES:-\${LANG:-}}}
    case "\$L" in C|C.*|POSIX|POSIX.*) L= ;; esac
    I=
    if grep -qs '^ID=steamos' /etc/os-release || [ -z "\$L" ]; then I=\$(idioma_de "\$(idioma_steam)"); fi
    [ -z "\$I" ] && I=\$(idioma_de "\$L")
    # PS3_IDIOMA_AUTO: não foi o jogador que escolheu, então a engine não troca o idioma de um save europeu
    [ -n "\$I" ] && export PS3_IDIOMA=\$I PS3_IDIOMA_AUTO=1
fi
cd "\$R/port/build_v3rz" && exec "\$W" gowa.exe "\$(z "\$R/jogo/GOWA.elf")" > "\$R/out/jogo.log" 2>&1
EOF
    chmod +x "$R/jogar.sh"
}
# o jogar.sh guarda o wine com que foi feito: com outro wine achado agora (um Proton instalado depois), ele se refaz
grep -qF "W=\${OTX_WINE:-$WINE}" "$R/jogar.sh" 2>/dev/null || rm -f "$OUT/7_jogar.ok"
# um jogar.sh de antes da atualização do prefixo pelo Proton (otx_proton) também se refaz
grep -qF otx_proton "$R/jogar.sh" 2>/dev/null || rm -f "$OUT/7_jogar.ok"
# e um de antes da janela no gamescope (report 1620)
grep -qF GAMESCOPE_WAYLAND_DISPLAY "$R/jogar.sh" 2>/dev/null || rm -f "$OUT/7_jogar.ok"
# e um de antes dos idiomas que só o disco europeu tem
grep -qF PS3_IDIOMA_AUTO "$R/jogar.sh" 2>/dev/null || rm -f "$OUT/7_jogar.ok"
etapa 7_jogar jogar

# ---------------------------------------------------------------------------- shaders pré-compilados (opcional)
shaders() {
    local u=$SERVIDOR/shaders/otavix010/gow-ascension-pc cache=$R/cache/rsx_shader_cache_v2 marca=$R/cache/shaders_pacote.txt
    mkdir -p "$cache"
    baixar "$u/shaders.zip.sha256" "$R/dl/shaders.zip.sha256" || return 1
    local sha; sha=$(awk '{print tolower($1)}' "$R/dl/shaders.zip.sha256")
    [ -f "$marca" ] && [ "$(cat "$marca")" = "$sha" ] && { msg 'shaders pré-compilados: já estão no cache'; return 0; }
    baixar "$u/shaders.zip" "$R/dl/shaders.zip" && confere "$sha" "$R/dl/shaders.zip" || return 1
    python3 - "$R/dl/shaders.zip" "$cache" <<'EOF'
import re, sys, zipfile, os
z = zipfile.ZipFile(sys.argv[1]); n = 0
for e in z.namelist():
    m = re.match(r'^rsx_shader_cache_v2/([VP]_[0-9a-f]{16}_[0-9a-f]{8}\.bin)$', e.replace('\\', '/'), re.I)   # o -match do PowerShell ignora caixa
    if not m: continue
    d = os.path.join(sys.argv[2], m.group(1))
    if os.path.exists(d): continue
    open(d, 'wb').write(z.read(e)); n += 1
print(f'{n} novos')
EOF
    rm -f "$R/dl/shaders.zip"; echo "$sha" > "$marca"
}
shaders >> "$LOG" 2>&1 || msg 'shaders pré-compilados não instalados; o jogo compila cada um na primeira vez'
msg "pronto. Para jogar: $R/jogar.sh  (log em out/jogo.log)"
