<#
.SYNOPSIS
  Gera e compila o God of War: Ascension a partir da SUA cópia do jogo.

.DESCRIPTION
  Faz tudo em ordem, e cada etapa pula se já foi feita (use -Refazer para refazer):
    1. confere as ferramentas (Visual Studio Build Tools com Clang, Python) e baixa o FFmpeg e a
       Otavix Engine PS3 (a engine compilada: runtime, cabeçalhos e o tradutor), conferidos pelo SHA-256;
    2. prepara os arquivos do jogo: disco, update 1.04 e decriptação do executável;
    3. prepara a libsre a partir do firmware oficial;
    4. traduz o código da PPU;
    5. traduz o código das SPUs;
    6. compila (a build portátil, AVX2; a nativa com AVX-512 só se escolhida);
    7. deixa o jogar.cmd pronto.
  Os logs de cada etapa ficam em out\gerar\.

.PARAMETER Disco
  Pasta com a cópia do disco BCUS98232 (a que contém PS3_GAME, ou uma pasta acima
  dela), ou o arquivo compactado com ela (.7z, .zip, .rar ou .iso decriptada): ele é
  extraído uma vez para disco\ (uns 35 GB) com o tar do Windows.
.PARAMETER Update
  O update 1.04: o arquivo .pkg, ou a pasta BCUS98232 já instalada no RPCS3
  (RPCS3\dev_hdd0\game\BCUS98232). Sem ele, o gerador baixa o update oficial
  do servidor da PlayStation (gratuito, 235 MB) e confere o SHA-1.
.PARAMETER Firmware
  O arquivo PS3UPDAT.PUP do site da PlayStation, a pasta do RPCS3 com o firmware
  instalado (File > Install Firmware) ou o arquivo libsre.sprx. Sem ele, o gerador
  baixa o PS3UPDAT.PUP oficial do servidor de atualização do PS3 (gratuito, ~200 MB).
.PARAMETER ChavesRpcs3
  Pasta com key_vault.cpp e key_vault.h do código-fonte do RPCS3. Se não for dada,
  os dois arquivos são baixados do repositório do RPCS3 para dl\rpcs3_chaves.

.PARAMETER Engine
  O pacote da Otavix Engine PS3 (otavix-engine-ps3-<versão>.zip) a usar no lugar do que o gerador
  baixa. Os arquivos dele são conferidos pelo manifesto; trocar de pacote refaz da etapa 3 em diante.

.PARAMETER RefazerDe
  Refaz da etapa N em diante. Depois de atualizar o port, -RefazerDe 4 retraduz e
  recompila sem repetir o disco, o update e o firmware.
.PARAMETER SemOtimizar
  Pula os passes de desempenho do código SPU (scripts\otimizar.py).
.EXAMPLE
  gerar.cmd     (clique duas vezes: pede as pastas em janelas)
.EXAMPLE
  .\gerar.ps1 -Disco D:\GOWA -Update C:\RPCS3\dev_hdd0\game\BCUS98232 -Firmware C:\RPCS3
.EXAMPLE
  .\gerar.ps1 -Disco D:\GOWA     (baixa o update 1.04 e o firmware oficiais sozinho)
#>
param(
    [string]$Disco = '',
    [string]$Update = '',
    [string]$Firmware = '',
    [string]$ChavesRpcs3 = '',
    [string]$Engine = '',
    [ValidateSet('auto', 'avx512', 'nativa', 'portatil')][string]$Build = 'auto',
    [int]$Jobs = 0,
    [switch]$SemOtimizar,
    [int]$RefazerDe = 0,
    [switch]$Refazer
)
$ErrorActionPreference = 'Stop'
# acentos certos no launcher e no console em qualquer idioma do Windows (report 1479: num Windows em árabe a
# mensagem saía embaralhada; em português também saía "nǜo" no launcher): este arquivo é UTF-8 com BOM, e a saída
# do gerador também vai em UTF-8, que é como o launcher a lê
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding } catch { }
# Reports 171, 180 e 181 (28/10): num Windows em árabe (cp1256) ou vietnamita (cp1258) o print com acento do
# unself.py dava UnicodeEncodeError depois de decriptar, e a geração parava. Os scripts Python falam UTF-8.
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'
$R = $PSScriptRoot
if ($R -match ' ') { throw "Coloque o projeto numa pasta sem espaços (agora: $R)" }
if (-not $Jobs) { $Jobs = [Environment]::ProcessorCount }
$SHA_GOWA = '813723ac4e091d79ea20ad2500b2e86cb0fd25f3736541431921273e7a77246d'
$FFMPEG_NOME = 'ffmpeg-n9.0-latest-win64-lgpl-shared-9.0'
$FFMPEG_URL = "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/$FFMPEG_NOME.zip"
# reports 267 e 298: a conexão com o GitHub caía no meio; primeiro a cópia no servidor do launcher (a mesma build de
# 16/10, conferida pelo sha256), o GitHub do BtbN fica de reserva
$FFMPEG_ESPELHO = "https://otavix-launcher.otavix-launcher-servidor.workers.dev/v1/arquivos/terceiros/ffmpeg/$FFMPEG_NOME.zip"
$FFMPEG_ESPELHO_SHA = 'f6affc440dd120d582e427bf2345b8c346bd1547851228cf2e7a75504663252b'
# Arquivos gratuitos da Sony, baixados dos servidores oficiais dela quando o jogador não
# indica os seus (nada deles vem neste repositório)
$UPDATE_URL = 'http://b0.ww.np.dl.playstation.net/tppkg/np/BCUS98232/BCUS98232_T76/5525fbb7b6b5456d/UP9000-BCUS98232_00-GOWABDPATCH00001-A0104-V0100-PE.pkg'
$UPDATE_SHA1 = '5a94c17aa07cb5181a505d3429c88ea3d9f4e4d0'   # do arquivo inteiro
# 18/11 (ordem do usuário): as versões do disco que o port aceita. O executável (GOWA.elf) é o MESMO nas três, byte a
# byte; mudam os dados do disco, os idiomas e os dados do update 1.04 (TPPS.PSARC), então cada disco usa o update
# dele. O disco diz qual é pelo TITLE_ID do PARAM.SFO (Conferir-Regiao); sem PARAM.SFO legível, vale a americana.
# lista = nome e tamanho dos arquivos que o jogo lê do disco ('' = sem lista: não tivemos esse disco para conferir).
$VERSOES = [ordered]@{
    'BCUS98232' = @{ nome = 'americana'; url = $UPDATE_URL; sha1 = $UPDATE_SHA1; lista = 'dados\disco_bcus98232.tsv' }
    'BCES01741' = @{ nome = 'europeia'; lista = 'dados\disco_bces01741.tsv'; sha1 = 'cc51f216ed9f7c6feb69964c0645b7890a045418'
                     url = 'http://b0.ww.np.dl.playstation.net/tppkg/np/BCES01741/BCES01741_T79/bf4bc83dffc6af5e/EP9000-BCES01741_00-GOWABDPATCH00001-A0104-V0100-PE.pkg' }
    'BCES01742' = @{ nome = 'europeia'; lista = ''; sha1 = '0f458704282da0fc2db9ca6ccfda5cb13383a6f2'
                     url = 'http://b0.ww.np.dl.playstation.net/tppkg/np/BCES01742/BCES01742_T77/5460f89ef2e9a406/EP9000-BCES01742_00-GOWABDPATCH00001-A0104-V0100-PE.pkg' }
}
$TITULO = 'BCUS98232'   # a versão do disco em uso
function Usar-Versao([string]$id) {
    if (-not $VERSOES.Contains($id) -or $id -eq $script:TITULO) { return }
    $script:TITULO = $id
    $script:UPDATE_URL = $VERSOES[$id].url
    $script:UPDATE_SHA1 = $VERSOES[$id].sha1
}
# report 1394: o servidor de atualização dos EUA pode recusar (403) conforme o país; as outras regiões servem o mesmo
# firmware (o libsre que sai dele é conferido pelo sha256 de qualquer jeito)
$PUP_REGIOES = 'us', 'eu', 'uk', 'jp', 'au'
function Pup-Lista([string]$reg) { "http://f${reg}01.ps3.update.playstation.net/update/ps3/list/$reg/ps3-updatelist.txt" }
# libsre.prx decriptado: o mesmo nos firmwares 4.x até o 4.93; a etapa 3 usa endereços fixos dele
$SHA_LIBSRE = '9e7ee6edc99b1d372686cf927b883b18f19ed4d32d1faf35e214cca4ae0737b6'
# A Otavix Engine PS3 (06/11): a engine vem compilada num pacote (o runtime, os cabeçalhos que o código gerado inclui
# e o tradutor do PPU e das SPUs em .exe), que vai para engine\. O código do jogo continua sendo traduzido e compilado
# aqui, a partir do disco do jogador, pelo tradutor do pacote. -Engine <zip> usa um pacote local no lugar do baixado.
$ENGINE_VERSAO = '0.13.10'
$ENGINE_NOME = "otavix-engine-ps3-$ENGINE_VERSAO"
$ENGINE_URLS = @("https://otavix-launcher.otavix-launcher-servidor.workers.dev/v1/arquivos/engine/ps3/$ENGINE_NOME.zip")
$ENGINE_SHA = '1ce235e07891e3801c0634706dd53961884d52a65bfe08be193b572fd1a7a23e'
$ENG = Join-Path $R 'engine'
$ENGINE_BIN = Join-Path $ENG 'bin'
# o tradutor das SPUs para os scripts de tradução do port (scripts\otx_ponte.py)
$env:OTX_SPU_LIFTER = Join-Path $ENGINE_BIN 'spu_traduz.exe'
$env:OTX_SPU_PONTE = Join-Path $ENGINE_BIN 'spu_ponte.exe'
$OUT = Join-Path $R 'out\gerar'
New-Item -ItemType Directory -Force $OUT | Out-Null
# reports 1435-1437 (22/11): os arquivos temporários do tradutor das SPUs iam para o %TEMP% do Windows, fora da pasta
# do port; agora ficam dentro dela, e uma exceção do antivírus para a pasta do port cobre tudo o que o gerador grava
$env:OTX_TMP = Join-Path $R 'out\tmp'
New-Item -ItemType Directory -Force $env:OTX_TMP | Out-Null
# -RefazerDe N: refaz da etapa N em diante (ex.: 4 depois de atualizar o port; o jogo e o
# firmware preparados nas etapas 2 e 3 continuam valendo)
if ($RefazerDe -gt 0) {
    Get-ChildItem $OUT -Filter '*.ok' | Where-Object { [int]($_.Name.Split('_')[0]) -ge $RefazerDe } | Remove-Item -Force
}
# Reports 470/473/474 (30/10): numa geração retomada, uma etapa marcada como feita pode ter perdido o que fez (antivírus,
# limpeza, pasta apagada) e a falha aparecia só etapas depois, sem dizer por quê. Etapa cuja saída sumiu é refeita.
foreach ($c in @(@('2_jogo', 'jogo\GOWA.elf'), @('3_firmware', 'fw\lle\libsre_image.bin'), @('3_firmware', 'port\lle_libsre\libsre_recomp.cpp'),
                 @('4_ppu', 'port\recompiled\ppu_hle_nids.cpp'), @('5_spu', 'port\spu\gowajm_0072DF80\spu_recomp.c'))) {
    $marca = Join-Path $OUT "$($c[0]).ok"
    if ((Test-Path -LiteralPath $marca) -and -not (Test-Path -LiteralPath (Join-Path $R $c[1]))) {
        Write-Host "[gerar] $($c[0]): marcada como feita, mas $($c[1]) sumiu; refazendo" -ForegroundColor Cyan
        Remove-Item -LiteralPath $marca -Force
    }
}
# a tradução do PPU (etapa 4) é refeita quando o tradutor muda: o código gerado no PC do jogador é do tradutor da
# geração anterior, e uma correção nele (31/10: dcbz sob a trava da linha, trava da tela de carregamento) só chega
# traduzindo de novo. A marca guarda o MD5 do tradutor (o manifesto do pacote da engine, com o SHA-256 de cada
# arquivo dele; antes, os .py de scripts\otx\ppu) e do preâmbulo (port\ppu_recomp_preambulo.h) que geraram o código;
# sem marca, também refaz. Uma marca de uma geração com o tradutor em .py nunca bate: a primeira com o pacote refaz.
# 12/11: a identidade do TRADUTOR de uma pasta de engine -- o tradutor_sha256 do manifesto (as fontes e dados do
# tradutor, que não mudam quando só o runtime muda); sem ele (engines até a 0.12.1), o MD5 do manifesto inteiro, como
# antes. Vazio sem engine.
function Id-Tradutor([string]$pasta) {
    $f = Join-Path $pasta 'manifesto.json'
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return '' }
    try { $t = (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).tradutor_sha256 } catch { $t = $null }
    if ($t) { return "tradutor $t" }
    return "manifesto $((Get-FileHash -LiteralPath $f -Algorithm MD5).Hash)"
}
$marcaLifter = Join-Path $R 'port\recompiled\lifter_md5.txt'
function Md5-Lifter {
    $arqs = @(Get-Item -LiteralPath (Join-Path $R 'port\ppu_recomp_preambulo.h')) +
            @(Get-Item -LiteralPath (Join-Path $R 'scripts\remendos_ppu.py')) +   # 11/11: remendo novo (Ouroboros) só chega traduzindo de novo
            @(Get-Item -LiteralPath (Join-Path $R 'dados\ganchos_ppu.json'))     # 13/11: ganchos das opções e trapaças
    $linhas = @($arqs | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($R.Length)) $((Get-FileHash -LiteralPath $_.FullName -Algorithm MD5).Hash)" }) + @(Id-Tradutor $ENG)
    $md5 = [Security.Cryptography.MD5]::Create()
    try { [BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($linhas -join "`n"))).Replace('-', '') } finally { $md5.Dispose() }
}
if ((Test-Path -LiteralPath (Join-Path $OUT '4_ppu.ok')) -and
    (-not (Test-Path -LiteralPath $marcaLifter) -or (Get-Content -LiteralPath $marcaLifter -Raw).Trim() -ne (Md5-Lifter))) {
    Write-Host '[gerar] 4_ppu: o tradutor do PPU mudou nesta atualização; traduzindo de novo' -ForegroundColor Cyan
    Remove-Item -LiteralPath (Join-Path $OUT '4_ppu.ok'), (Join-Path $OUT '6_compilar.ok'), (Join-Path $OUT '7_jogar.ok') -Force -ErrorAction SilentlyContinue
}
# o mesmo para a tradução das SPUs (etapa 5; 03/11, correção do som picotado): o código SPU é gerado no PC do jogador
# pelos scripts da geração (tradutor, entradas, passes de desempenho), e uma correção neles só chega traduzindo de
# novo. A marca guarda o MD5 de todos esses arquivos (e se a geração foi sem os passes de desempenho); sem marca, refaz.
# Entra também o tradutor das SPUs nosso (o manifesto do pacote da engine: o spu_traduz.exe e o spu_workloads.exe).
$marcaSpu = Join-Path $R 'port\spu\spu_md5.txt'
function Md5-Spu {
    $arqs = @(Get-ChildItem -LiteralPath (Join-Path $R 'scripts') -Filter *.py -File -ErrorAction SilentlyContinue) +
            @(Get-ChildItem -LiteralPath (Join-Path $R 'scripts_edge') -Filter *.py -File -ErrorAction SilentlyContinue) +
            @(Get-ChildItem -LiteralPath (Join-Path $R 'dados') -Filter *.txt -File -ErrorAction SilentlyContinue)
    $linhas = @($arqs | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($R.Length)) $((Get-FileHash -LiteralPath $_.FullName -Algorithm MD5).Hash)" }) + @(Id-Tradutor $ENG)
    $txt = ($linhas -join "`n") + $(if ($SemOtimizar) { "`nsem_otimizar" } else { '' })
    $md5 = [Security.Cryptography.MD5]::Create()
    try { [BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($txt))).Replace('-', '') } finally { $md5.Dispose() }
}
if ((Test-Path -LiteralPath (Join-Path $OUT '5_spu.ok')) -and
    (-not (Test-Path -LiteralPath $marcaSpu) -or (Get-Content -LiteralPath $marcaSpu -Raw).Trim() -ne (Md5-Spu))) {
    Write-Host '[gerar] 5_spu: a tradução das SPUs mudou nesta atualização; traduzindo de novo' -ForegroundColor Cyan
    Remove-Item -LiteralPath (Join-Path $OUT '5_spu.ok'), (Join-Path $OUT '6_compilar.ok'), (Join-Path $OUT '7_jogar.ok') -Force -ErrorAction SilentlyContinue
}
# Report 398 (30/10) e parecidos: um PATH sem a pasta do Windows deixa o cmd, o robocopy e o icacls sem achar
$sis = @("$env:SystemRoot\System32", $env:SystemRoot, "$env:SystemRoot\System32\Wbem", "$env:SystemRoot\System32\WindowsPowerShell\v1.0")
$noPath = @($env:PATH -split ';' | ForEach-Object { $_.Trim('"', ' ').TrimEnd('\') })
$faltam = @($sis | Where-Object { $noPath -notcontains $_ })
if ($faltam) { $env:PATH = ($faltam -join ';') + ';' + $env:PATH }

function Msg($t) { Write-Host "[gerar] $t" -ForegroundColor Cyan }
# Tamanho em MB/GB com ponto decimal fixo: o {0:N0} seguia a cultura do Windows (no indiano saía "7,68,45,945").
function Tamanho([int64]$n) { $c = [Globalization.CultureInfo]::InvariantCulture; if ($n -ge 1GB) { ($n / 1GB).ToString('0.00', $c) + ' GB' } elseif ($n -ge 1MB) { ($n / 1MB).ToString('0.0', $c) + ' MB' } else { $n.ToString($c) + ' bytes' } }

# Report 902 (06/11): duas gerações ao mesmo tempo na mesma pasta brigavam pelos mesmos arquivos (o log
# da etapa 4 "sendo usado por outro processo"). Uma trava por pasta de instalação: a segunda para logo,
# com aviso. A trava some sozinha quando o processo termina (mesmo se ele for fechado à força).
$nomeTrava = 'Local\OtavixGerar_' + [BitConverter]::ToString(
    [Security.Cryptography.SHA1]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($R.ToLowerInvariant()))).Replace('-', '').Substring(0, 16)
$global:GerarTrava = New-Object Threading.Mutex($false, $nomeTrava)
$temTrava = $false
try { $temTrava = $global:GerarTrava.WaitOne(0) } catch [Threading.AbandonedMutexException] { $temTrava = $true }
if (-not $temTrava) {
    # report 1326 (17/11): a trava é do Windows e some junto com o processo; "já existe" quer dizer que há mesmo
    # outra geração viva nesta pasta, em geral uma janela esquecida ou uma geração que ficou parada. A mensagem
    # diz qual processo é e como encerrá-lo.
    $outros = @()
    try {
        $padrao = '*' + [Management.Automation.WildcardPattern]::Escape($R) + '*'
        $outros = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -like '*gerar.ps1*' -and $_.CommandLine -like $padrao } |
            ForEach-Object { "processo $($_.ProcessId), aberto há $([int]((Get-Date) - $_.CreationDate).TotalMinutes) min" })
    } catch { }
    $quem = if ($outros) { ' (' + ($outros -join '; ') + ')' } else { '' }
    throw ("já existe uma geração deste jogo rodando nesta pasta ($R)$quem. Espere ela terminar ou feche a outra janela da " +
           'geração. Se não houver janela nenhuma, a geração anterior ficou parada: feche o Otavix Launcher (ou encerre o ' +
           '"Windows PowerShell" no Gerenciador de Tarefas) e gere de novo.')
}
# roda um programa externo sem que o stderr dele vire exceção: no Windows PowerShell 5.1,
# com ErrorActionPreference = Stop, qualquer linha no stderr de um comando nativo lança
# (mesmo com 2>$null) antes do teste do $LASTEXITCODE. Quem chama confere o $LASTEXITCODE.
function SemExcecao([scriptblock]$bloco) {
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $bloco } finally { $ErrorActionPreference = $eap }
}

# os programas em execução cujo .exe está dentro de uma pasta (report 1336: quem segura a pasta da engine)
function Processos-Na-Pasta([string]$pasta) {
    $base = $pasta.TrimEnd('\') + '\'
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Id -ne $PID -and $_.Path -and $_.Path.StartsWith($base, [StringComparison]::OrdinalIgnoreCase) })
}

# ---------------------------------------------------------------------------- entradas (janelas se faltarem)
function Escolher-Pasta([string]$texto) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = $texto
        $d.ShowNewFolderButton = $false
        if ($d.ShowDialog() -eq 'OK') { return $d.SelectedPath }
        return ''
    } catch { return (Read-Host $texto) }
}
$marcaJogo = Join-Path $OUT '2_jogo.ok'
if (-not $Disco -and ($Refazer -or -not (Test-Path $marcaJogo))) {
    $Disco = Escolher-Pasta 'Escolha a pasta com a cópia do DISCO do God of War: Ascension (americano BCUS98232 ou europeu BCES01741) -- a que contém PS3_GAME'
    if (-not $Disco) { throw 'sem a pasta do disco' }
}
# reports 1011/1016 (09/11): o disco escolhido numa unidade que não existe (pendrive ou HD externo desligado, letra
# trocada) parava com o erro cru do PowerShell no primeiro Join-Path
if ($Disco) {
    $unid = [IO.Path]::GetPathRoot($Disco)
    if ($unid -and -not (Test-Path -LiteralPath $unid)) {
        throw ("a unidade $unid do disco do jogo ($Disco) não existe neste PC agora. Se o jogo está num HD externo ou " +
               "pendrive, ligue-o (a letra precisa ser a mesma) ou escolha de novo o arquivo ou a pasta do jogo no launcher.")
    }
}
# reports 1590-1595 (06/12): falta de espaço e .iso criptografada (Redump) só paravam a geração na etapa 2_jogo,
# depois das ferramentas (o Visual Studio pode levar meia hora para instalar). Quando o disco escolhido é um arquivo
# e ainda vai ser extraído, as duas coisas são conferidas aqui, antes de tudo; as conferências da etapa 2 continuam.
# Uma .iso é lida direto (ISO 9660: o sistema de arquivos de um disco de PS3 não é cifrado nem nas cópias
# criptografadas, o conteúdo dos arquivos é): todo .PSARC de uma cópia decriptada começa com "PSAR" (ver
# Conferir-Arquivos, report 1365). Qualquer coisa que não dê para ler aqui fica para a etapa 2, como antes.
function Iso-Cabecalho([string]$iso, [string[]]$caminho) {
    $fs = $null
    try {
        $fs = [IO.File]::OpenRead($iso)
        $s = New-Object byte[] 2048
        $fs.Position = 16 * 2048
        if ($fs.Read($s, 0, 2048) -ne 2048 -or $s[0] -ne 1 -or [Text.Encoding]::ASCII.GetString($s, 1, 5) -ne 'CD001') { return $null }
        $lba = [BitConverter]::ToUInt32($s, 156 + 2); $tam = [BitConverter]::ToUInt32($s, 156 + 10)
        foreach ($nome in $caminho) {
            if ($tam -gt 4MB) { return $null }
            $d = New-Object byte[] $tam
            $fs.Position = [int64]$lba * 2048
            if ($fs.Read($d, 0, $tam) -ne $tam) { return $null }
            $achou = $false; $i = 0
            while ($i -lt $tam) {
                $n = $d[$i]
                if ($n -eq 0) { $i = ([math]::Floor($i / 2048) + 1) * 2048; continue }
                if ($i + 33 -gt $tam) { break }
                $nl = $d[$i + 32]
                $nr = ([Text.Encoding]::ASCII.GetString($d, $i + 33, $nl) -split ';')[0].TrimEnd('.')
                if ($nr -ieq $nome) {
                    $lba = [BitConverter]::ToUInt32($d, $i + 2); $tam = [BitConverter]::ToUInt32($d, $i + 10)
                    $achou = $true; break
                }
                $i += $n
            }
            if (-not $achou) { return $null }
        }
        $cab = New-Object byte[] 4
        $fs.Position = [int64]$lba * 2048
        if ($fs.Read($cab, 0, 4) -ne 4) { return $null }
        return [Text.Encoding]::ASCII.GetString($cab)
    } catch { return $null } finally { if ($fs) { $fs.Dispose() } }
}
if ($Disco -and ($Refazer -or -not (Test-Path $marcaJogo)) -and (Test-Path -LiteralPath $Disco -PathType Leaf) -and
    $Disco -match '\.(7z|zip|rar|iso)$' -and -not (Test-Path -LiteralPath (Join-Path $R 'disco\*'))) {
    $precisa = [math]::Max(36GB, (Get-Item -LiteralPath $Disco).Length * 1.1)
    $livre = (Get-PSDrive -Name $R.Substring(0, 1)).Free
    if ($livre -lt $precisa) {
        throw ("pouco espaço para extrair o disco: {0:N0} GB livres em {1}, e o jogo extraído ocupa uns 35 GB. Libere espaço nessa unidade e gere de novo." -f ($livre / 1GB), $R.Substring(0, 2))
    }
    if ($Disco -match '\.iso$') {
        foreach ($nome in @('GAME.PSARC', 'SHELL.PSARC')) {
            $cab = Iso-Cabecalho $Disco @('PS3_GAME', 'USRDIR', $nome)
            if ($cab -and $cab -ne 'PSAR') {
                throw ('a sua cópia do jogo está criptografada: os arquivos estão lá, mas o conteúdo vem cifrado (é o caso ' +
                       'das .iso da Redump, feitas para gravar em disco; o ' + $nome + ' não começa como um pacote do jogo), e ' +
                       'com ela o jogo abre e fecha sozinho. O port precisa de uma cópia decriptada: a pasta com PS3_GAME ' +
                       'tirada do seu PS3 ou do RPCS3, ou uma .iso decriptada. No launcher, clique em "Escolher o disco de ' +
                       'novo" e escolha essa cópia.')
            }
            if ($cab) { break }
        }
    }
}
# sem -Update / -Firmware: baixa os oficiais (etapas 2 e 3)
if (-not $Update) { $Update = 'auto' }
if (-not $Firmware) { $Firmware = 'auto' }
# baixa um arquivo grande (curl.exe do Windows; senão Invoke-WebRequest), por um .part
# reports 546-549: o curl baixava em silêncio (o FFmpeg tem 77 MB, o update 235 MB) e o launcher mostrava só o
# cabeçalho da etapa durante minutos; o jogador achou que travou e cancelou (o cancelar sai com código 1, sem
# mensagem). O tamanho baixado vai para o log da etapa a cada 3 s, que é a linha que o launcher mostra.
function Curl-Com-Progresso([string]$exe, [string]$url, [string]$part, [string]$extra) {
    $si = New-Object Diagnostics.ProcessStartInfo
    $si.FileName = $exe
    # report 1641 (14/12): o download do FFmpeg parou em 2 MB e o curl ficou esperando para sempre (sem limite de
    # tempo, a conexão travada nunca dava erro). Abaixo de 20 KB/s por 1 minuto ele desiste (curl 28), o --retry
    # repete e, se o servidor continuar travado (~4 min), quem chamou passa para a fonte de reserva
    $si.Arguments = "-L --fail --retry 3 --speed-limit 20480 --speed-time 60 --silent --show-error $extra -o `"$part`" `"$url`""
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true; $si.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($si)
    $err = $p.StandardError.ReadToEndAsync()
    $nome = Split-Path -Leaf ($part -replace '\.part$', '')
    $ultimo = -1
    while (-not $p.WaitForExit(3000)) {
        $mb = 0; try { $mb = [int]((Get-Item -LiteralPath $part -ErrorAction Stop).Length / 1MB) } catch { }
        if ($mb -ne $ultimo) {
            $ultimo = $mb
            if ($script:LOG) { Anotar $script:LOG "baixando $nome... $mb MB" }
        }
    }
    $p.WaitForExit()
    $e = $err.Result
    if ($e -and $script:LOG) { Anotar $script:LOG $e.Trim() }
    return $p.ExitCode
}
function Baixar([string]$url, [string]$destino) {
    New-Item -ItemType Directory -Force (Split-Path $destino) | Out-Null
    $part = "$destino.part"
    Remove-Item $part -ErrorAction SilentlyContinue
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    $erroCurl = $null
    if ($curl) {
        # report 453: o Windows (antivírus ou política) não deixava o curl.exe rodar ("Acesso negado"): o PowerShell
        # parava a geração na hora. Agora isso cai no download pelo próprio PowerShell, abaixo.
        try {
            $cod = Curl-Com-Progresso $curl.Source $url $part ''
            # curl 35 (CRYPT_E_NO_REVOCATION_CHECK): a rede ou o antivírus do jogador não deixa o schannel consultar a
            # revogação do certificado (report 47 do launcher, no Dante); de novo sem essa consulta, o certificado ainda conferido
            if ($cod -eq 35) { $cod = Curl-Com-Progresso $curl.Source $url $part '--ssl-no-revoke' }
            # reports 1057 e 1061 (10/11): conexão cortada no meio (curl 56) ou resposta vazia (curl 52), comuns em
            # redes que derrubam conexões longas; o --retry do curl não repete esses. Até 3 tentativas a mais, com
            # espera crescente, continuando de onde parou (-C -), antes do download pelo PowerShell.
            # (o 28, parado ou lento demais, não entra aqui: o --retry do próprio curl já o repete 3 vezes, ~4 min)
            for ($t = 1; $t -le 3 -and $cod -in 7, 18, 52, 55, 56; $t++) {
                Msg "a conexão caiu no download (curl $cod); tentando de novo em $(5 * $t) s ($t de 3)"
                Start-Sleep -Seconds (5 * $t)
                $cod = Curl-Com-Progresso $curl.Source $url $part '-C - --retry-all-errors --retry-delay 3'
                if ($cod -eq 33) { Remove-Item $part -ErrorAction SilentlyContinue; $cod = Curl-Com-Progresso $curl.Source $url $part '--retry-all-errors --retry-delay 3' }
            }
            # report 1641: travado ou lento demais mesmo depois das tentativas do curl. O download pelo PowerShell não
            # tem limite de tempo e ficaria parado no mesmo servidor: a falha volta para quem chamou (o FFmpeg passa
            # para o GitHub; os shaders seguem sem o pacote)
            if ($cod -ne 0) { $erroCurl = "curl $cod" }
        } catch {
            $cod = $null
            $erroCurl = "o curl.exe não pôde rodar: $($_.Exception.Message)"
        }
        if ($cod -eq 28) {
            Remove-Item $part -ErrorAction SilentlyContinue
            throw "o download de $url ficou parado ou abaixo de 20 KB/s por mais de 1 minuto, mesmo tentando de novo (curl 28)"
        }
    }
    if (-not $curl -or $erroCurl) {
        if ($erroCurl) { Msg "download pelo curl falhou ($erroCurl); tentando pelo PowerShell" }
        Remove-Item $part -ErrorAction SilentlyContinue
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        try { Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing }
        catch { throw "falhou o download de $url ($(if ($erroCurl) { "$erroCurl; " })PowerShell: $($_.Exception.Message))" }
    }
    Move-Item $part $destino -Force
}
# escreve no log da etapa (-Novo: do zero). O launcher lê esse arquivo a cada meio segundo para
# mostrar o progresso, e o Add-Content/Set-Content do PowerShell 5.1 falha ("sendo usado por outro
# processo") se ele estiver aberto, mesmo só para leitura: aqui ele é aberto compartilhando leitura e
# escrita e, se ainda assim estiver ocupado, a escrita é tentada de novo
function Anotar([string]$arq, [string]$texto, [switch]$Novo) {
    $b = [Text.Encoding]::UTF8.GetBytes("$texto`r`n")
    for ($i = 0; ; $i++) {
        try {
            $fs = New-Object IO.FileStream($arq, $(if ($Novo) { 'Create' } else { 'Append' }), 'Write', 'ReadWrite')
            try { $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }
            return
        } catch {
            # o erro do .NET vem embrulhado pelo PowerShell; só "arquivo em uso" (o launcher lendo) vale tentar de novo
            $ex = $_.Exception
            while ($ex.InnerException) { $ex = $ex.InnerException }
            $emUso = $ex -is [IO.IOException] -and -not ($ex -is [IO.FileNotFoundException]) -and
                     -not ($ex -is [IO.DirectoryNotFoundException]) -and -not ($ex -is [IO.PathTooLongException])
            if (-not $emUso -or $i -ge 50) { Falha-Gravacao $arq $ex.Message }
            Start-Sleep -Milliseconds 100
        }
    }
}
# Report 1449 (22/11): logo o primeiro log ("out\gerar\1_ferramentas.log") não pôde ser criado -- "Could not find file"
# ao CRIAR um arquivo numa pasta que acabou de ser criada. É o erro que aparece quando uma proteção do Windows barra a
# gravação (antivírus com proteção contra ransomware, "Acesso controlado a pastas" da Segurança do Windows); pasta que
# não existe dá "parte do caminho", e arquivo somente leitura, "acesso negado". Antes, o jogador via a exceção crua.
function Falha-Gravacao([string]$arq, [string]$erro) {
    throw ("o Windows não deixou o gerador gravar na pasta do port (${arq}: $erro). Isso acontece quando o antivírus " +
           '(proteção contra ransomware) ou o "Acesso controlado a pastas" da Segurança do Windows barra a gravação, ou ' +
           "quando o drive está protegido contra gravação. Antivírus neste PC: $(Antivirus-Do-PC). Libere a pasta $R " +
           'no antivírus (ou o gerador e o PowerShell no "Acesso controlado a pastas"), ou mova a pasta gow-ascension ' +
           'para outro lugar, como C:\Jogos\gow-ascension, e gere de novo.')
}
# roda um comando nativo pelo cmd (stdout e stderr no log da etapa); falha = exceção com o log
function Exec([string]$log, [string]$linha) {
    Anotar $log "`r`n> $linha"
    cmd /c "$linha >> `"$log`" 2>&1"
    if ($LASTEXITCODE -ne 0) {
        $cauda = Get-Content $log -Tail 25 | Out-String
        Write-Host $cauda -ForegroundColor DarkGray
        # reports 1047, 1049 e 1062 (10/11): o Windows bloqueou um programa do gerador ("bloqueado pela política do
        # Device Guard", o Controle Inteligente de Aplicativos ou o Controle de Aplicativos do Windows Defender)
        # (12/11, report 1115: o Python diz "[WinError 4551] Uma política de Controle de Aplicativo bloqueou", no singular)
        if ($cauda -match 'Device Guard|Application Control|Controle de Aplicativo|Controle Inteligente|Smart App Control|WinError 4551') {
            throw ("o Windows bloqueou um programa do gerador (o Controle Inteligente de Aplicativos, também chamado " +
                   "Device Guard): $linha. Em Segurança do Windows > Controle de aplicativos e navegador > Controle " +
                   "Inteligente de Aplicativos, deixe Desativado e gere de novo. Atenção: depois de desligado, o Windows " +
                   "só deixa ligar de novo reinstalando o sistema.`r`nlog completo: $log")
        }
        # reports 1435-1437: um programa da engine chamado pelos scripts de tradução saiu sem erro e sem gravar nada
        if ($cauda -match 'OTX_SEM_SAIDA: (.+)') { Falha-Sem-Saida $Matches[1].Trim() }
        throw "falhou (código $LASTEXITCODE): $linha`r`nlog completo: $log"
    }
}
# os antivírus registrados no Windows (Central de Segurança; não precisa de administrador), para a mensagem abaixo
function Antivirus-Do-PC {
    try {
        $n = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop |
               ForEach-Object { $_.displayName } | Where-Object { $_ } | Select-Object -Unique)
        if ($n.Count) { return ($n -join ', ') }
    } catch { }
    return 'não identificado'
}
# Reports 1435-1441 e 1438 (22/11, uma mesma instalação): um programa da engine (pkg.exe, spu_workloads.exe,
# spu_ponte.exe, spu_traduz.exe) terminou com código 0, sem escrever nada no log e sem gravar a saída -- depois de ter
# funcionado antes na mesma geração --, e a cada geração a pasta engine aparecia com arquivos faltando ou mudados. É o
# que acontece quando um antivírus põe o programa em quarentena ou o roda isolado ("sandbox", contenção automática):
# o que ele grava não chega à pasta. Antes isso aparecia como traceback do Python ou "robocopy 16".
function Falha-Sem-Saida([string]$oque) {
    $av = Antivirus-Do-PC
    if ($script:LOG) { Anotar $script:LOG "[gerar] sem saída: $oque | antivírus: $av" }
    throw ("um programa do gerador terminou sem erro, mas o que ele devia gravar não apareceu ($oque). Isso acontece " +
           'quando o antivírus bloqueia, põe em quarentena ou roda isolado ("sandbox"/contenção automática) os ' +
           "programas da engine. Antivírus neste PC: $av. Abra o antivírus, restaure o que ele tiver posto em quarentena " +
           "da pasta $R, adicione essa pasta às exceções (exclusões) dele e gere de novo.")
}
# report 1449: antes de qualquer etapa, confere se dá para criar um arquivo em out\gerar (o New-Item -Force não
# reclama nem de uma junção quebrada no lugar da pasta)
$sonda = Join-Path $OUT '.sonda_gravacao'
try {
    [IO.File]::WriteAllText($sonda, 'ok')
    Remove-Item -LiteralPath $sonda -Force -ErrorAction SilentlyContinue
} catch {
    $ex = $_.Exception
    while ($ex.InnerException) { $ex = $ex.InnerException }
    Falha-Gravacao $sonda $ex.Message
}
function Etapa([string]$nome, [scriptblock]$corpo) {
    $marca = Join-Path $OUT "$nome.ok"
    if ((Test-Path $marca) -and -not $Refazer) { Msg "${nome}: já feita (pulando)"; return }
    $script:LOG = Join-Path $OUT "$nome.log"
    Anotar $script:LOG "== $nome $(Get-Date)" -Novo
    Msg "$nome ..."
    $t0 = Get-Date
    & $corpo
    Set-Content -Path $marca -Value (Get-Date) -Encoding UTF8
    Msg ("{0}: ok ({1:N0} s)" -f $nome, ((Get-Date) - $t0).TotalSeconds)
}

# ---------------------------------------------------------------------------- ferramentas
# report 535: um Python 3.15 (do instalador novo da python.org) sem parte da biblioteca padrão ("Standard library
# module 'tempfile' was not found") passava na conferência da versão e parava a geração no unself.py. O candidato
# só serve se importar o que as ferramentas usam.
$TESTE_PY = 'import sys, tempfile, urllib.request, ssl, zlib, hashlib, json, ctypes; print(sys.version_info[0]*100+sys.version_info[1])'
function Python-Roda([string]$c) {
    $v = SemExcecao { & $c -c "import sys; print(sys.version_info[0]*100+sys.version_info[1])" 2>$null }
    return ("$(@($v)[0])" -match '^\d+$')
}
# o "python" do PATH pode não servir: o atalho da Microsoft Store (abre a loja) ou o Python de outro programa, sem
# pip (report 85 do launcher: o do Inkscape vinha primeiro e o "pip install" parou a geração). Escolhe um Python
# 3.10+ com pip, o do lançador py primeiro e depois cada python do PATH, e põe a pasta dele na frente do PATH
# desta geração; um 3.10+ sem pip recebe o pip pelo ensurepip. Nenhum: a etapa 1_ferramentas diz o que instalar.
function Escolher-Python {
    if ($env:GOWA_TESTE_SEM_PYTHON -eq '1') { return $null }   # teste dos reports 470/473/474
    $cands = @()
    $e = SemExcecao { cmd /c 'py -3 -c "import sys; print(sys.executable)" 2>nul' }
    if ($LASTEXITCODE -eq 0 -and $e) { $cands += "$(@($e)[0])".Trim() }
    $w = SemExcecao { cmd /c 'where python 2>nul' }
    if ($w) { $cands += @($w | ForEach-Object { "$_".Trim() }) }
    # os outros Pythons que o lançador py conhece (o "py -3" pode ser justamente o incompleto)
    $l = SemExcecao { cmd /c 'py --list-paths 2>nul' }
    if ($l) { $cands += @($l | ForEach-Object { if ("$_" -match '([A-Za-z]:\\.*python\.exe)\s*$') { $matches[1] } }) }
    # reports 846/855: um Python instalado sem "Add python.exe to PATH" e sem o lançador py passava na conferência do
    # launcher (que procura nas pastas comuns e no registro) e a geração parava aqui dizendo que faltava. Mesma busca.
    foreach ($p in @("$env:LOCALAPPDATA\Programs\Python", "$env:LOCALAPPDATA\Python", $env:ProgramFiles, ${env:ProgramFiles(x86)}, "$env:SystemDrive\")) {
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
        $cands += @(Get-ChildItem -LiteralPath $p -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -like 'Python3*' -or $_.Name -like 'pythoncore-3*' } |
                    Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName 'python.exe' })
    }
    foreach ($k in 'HKCU:\Software\Python\PythonCore', 'HKLM:\Software\Python\PythonCore', 'HKLM:\Software\WOW6432Node\Python\PythonCore') {
        foreach ($v in @(Get-ChildItem $k -ErrorAction SilentlyContinue)) {
            $ip = Get-ItemProperty (Join-Path $v.PSPath 'InstallPath') -ErrorAction SilentlyContinue
            if ($ip.ExecutablePath) { $cands += "$($ip.ExecutablePath)" }
            elseif ($ip.'(default)') { $cands += (Join-Path "$($ip.'(default)')" 'python.exe') }
        }
    }
    $semPip = $null
    foreach ($c in ($cands | Where-Object { $_ -and $_ -notmatch '\\WindowsApps\\' } | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $c)) { continue }
        $v = SemExcecao { & $c -c $TESTE_PY 2>$null }
        if (-not ("$(@($v)[0])" -match '^\d+$')) { if (Python-Roda $c) { Msg "o Python em $c está incompleto (falta parte da biblioteca padrão): ignorado" }; continue }
        if ([int]"$(@($v)[0])" -lt 310) { continue }
        $null = SemExcecao { & $c -m pip --version 2>$null }
        if ($LASTEXITCODE -eq 0) { return $c }
        if (-not $semPip) { $semPip = $c }
    }
    if ($semPip) {
        Msg "o Python em $semPip não tem pip; instalando o pip nele (ensurepip)"
        $null = SemExcecao { & $semPip -m ensurepip --user 2>$null }
        $null = SemExcecao { & $semPip -m pip --version 2>$null }
        if ($LASTEXITCODE -eq 0) { return $semPip }
        # report 336: o pip só servia para o pycryptodome, e o AES agora tem reserva no próprio Windows
        # (scripts\aes_cng.py): um Python sem pip também serve
        Msg "o Python em $semPip não tem pip e não deu para instalar; segue sem ele (o AES vem do Windows)"
        return $semPip
    }
    # reports 470/473/474: o Python da Microsoft Store (real, não o atalho que abre a loja) só existe em \WindowsApps\;
    # por último, ele serve se rodar e for 3.10+ (o atalho falha na conferência da versão)
    # report 1034: o executável dentro de C:\Program Files\WindowsApps\ não roda direto ("Access is denied"); o que roda
    # é o alias de execução em %LOCALAPPDATA%\Microsoft\WindowsApps. Os aliases vêm antes, o python.exe primeiro (as
    # ferramentas chamam "python" pelo PATH), e a pasta de Program Files nunca entra no PATH.
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    $loja = @()
    if (Test-Path -LiteralPath $alias) {
        $loja += @('python.exe', 'python3.exe' | ForEach-Object { Join-Path $alias $_ } | Where-Object { Test-Path -LiteralPath $_ })
        $loja += @(Get-ChildItem -LiteralPath $alias -Filter 'python3.*.exe' -ErrorAction SilentlyContinue |
                   Sort-Object Name -Descending | ForEach-Object { $_.FullName })
    }
    $loja += @($cands | Where-Object { $_ -match '\\WindowsApps\\' -and $_ -notmatch '\\Program Files\\WindowsApps\\' })
    foreach ($c in ($loja | Where-Object { $_ } | Select-Object -Unique)) {
        $v = SemExcecao { & $c -c $TESTE_PY 2>$null }
        if ("$(@($v)[0])" -match '^\d+$' -and [int]"$(@($v)[0])" -ge 310) { return $c }
    }
    return $null
}
$py = Escolher-Python
# report 1495 (25/11): o Python escolhido pode ser o python3.13.exe da Microsoft Store, com o "python" do PATH sendo
# o atalho que só abre a loja (código 9009 no unself.py). Os scripts rodam pelo caminho completo do escolhido.
$PYC = if ($py) { "`"$py`"" } else { 'python' }
if ($py) {
    $env:PATH = (Split-Path -Parent $py) + ';' + $env:PATH
    Msg "Python: $py"
}
# Reports 470/473/474: a etapa 1 marcada como feita não garante que o Python e o FFmpeg ainda estejam aqui (desinstalado,
# pasta dl apagada); sem eles a geração parava etapas depois. A etapa 1 volta, confere e diz o que falta.
$marca1 = Join-Path $OUT '1_ferramentas.ok'
if ((Test-Path -LiteralPath $marca1) -and
    (-not $py -or -not (Test-Path (Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME\include\libavcodec")) -or
     -not (Test-Path (Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME\bin\*.dll")) -or
     # report 1133 (13/11): extraído pela metade, sem a pasta lib (a compilação parava em "Cannot find path ...\lib\")
     -not (Test-Path (Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME\lib\avcodec.lib")))) {
    Msg "1_ferramentas: $(if (-not $py) { 'nenhum Python 3.10+ achado' } else { 'o FFmpeg sumiu da pasta dl' }); conferindo de novo"
    Remove-Item -LiteralPath $marca1 -Force
}

$VS = $null
function Achar-VS {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) { return $null }
    # report 350: o -latest escolhia um Visual Studio 2026 Enterprise com o componente Clang mas sem o
    # vcvars64.bat (C++ incompleto); agora só serve uma instalação com o vcvars64.bat e o clang-cl, e a 2022
    # (a testada) vem antes das outras
    # report 532: no PowerShell 5.1 o ConvertFrom-Json devolve o array JSON como UM objeto; com duas instalações, os
    # dois caminhos saíam juntos ("...\2022\BuildTools C:\...\18\Community"). O ForEach-Object separa os itens.
    $todas = @(& $vswhere -all -products * -requires Microsoft.VisualStudio.Component.VC.Llvm.Clang -format json | ConvertFrom-Json | ForEach-Object { $_ })
    $boas = @($todas | Where-Object {
        (Test-Path (Join-Path $_.installationPath 'VC\Auxiliary\Build\vcvars64.bat')) -and
        (Test-Path (Join-Path $_.installationPath 'VC\Tools\Llvm\x64\bin\clang-cl.exe')) })
    if (-not $boas.Count) { return $null }
    $boa = $boas | Sort-Object @{ Expression = { if ("$($_.installationVersion)" -like '17.*') { 0 } else { 1 } } },
                               @{ Expression = { [version]("$($_.installationVersion)" -replace '[^0-9.].*$', '') }; Descending = $true } |
           Select-Object -First 1
    return $boa.installationPath
}
# report 511: o "setup.exe modify ... --wait" pelo cmd voltou na hora (o setup.exe pede a elevação e devolve o
# controle) e a compilação de novo veio antes do componente. Agora o pedido de administrador é do próprio
# Start-Process, que espera; depois espera os processos do instalador terminarem (até 40 min).
function Instalar-ComponenteVS([string]$inst, [string[]]$comp, [string]$pasta = $VS) {
    $logVs = Join-Path $OUT 'vs_instala.log'
    $args_ = @('modify', '--installPath', "`"$pasta`"") + @($comp | ForEach-Object { '--add', $_ }) + @('--passive', '--norestart')
    try {
        $p = Start-Process -FilePath $inst -ArgumentList $args_ -Verb RunAs -Wait -PassThru -ErrorAction Stop
        Anotar $logVs "$(Get-Date) setup.exe $($args_ -join ' '): código $($p.ExitCode)"
    } catch {
        # o jogador recusou a permissão de administrador (ou o Windows não deixou pedir)
        Anotar $logVs "$(Get-Date) setup.exe $($args_ -join ' '): não abriu ($($_.Exception.Message))"
        Msg "o instalador do Visual Studio não abriu ($($_.Exception.Message))"
        return
    }
    $t0 = Get-Date
    while (((Get-Date) - $t0).TotalMinutes -lt 40) {
        $vivos = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -in 'vs_installer.exe', 'vs_installershell.exe', 'vs_setup_bootstrapper.exe' -or
            ($_.Name -eq 'setup.exe' -and (-not $_.ExecutablePath -or $_.ExecutablePath -like '*\Microsoft Visual Studio\Installer\*')) })
        if (-not $vivos.Count) { break }
        Start-Sleep -Seconds 5
    }
}
Etapa '1_ferramentas' {
    $falta = @()
    # "python" pode ser o atalho da Microsoft Store (abre a loja, não roda nada)
    # o escolhido acima (o "python" do PATH sozinho não acha o que só está nas pastas comuns ou no registro)
    $v = ''
    if ($py) { $v = "$(@(SemExcecao { & $py -c 'import sys; print(sys.version_info[0]*100+sys.version_info[1])' 2>$null })[0])" }
    if (-not ($v -match '^\d+$')) { $falta += 'Python 3 (winget install Python.Python.3.12) -- e feche/abra o terminal depois' }
    elseif ([int]$v -lt 310) { $falta += 'Python 3.10 ou mais novo' }
    if (-not (Achar-VS)) {
        $falta += 'Visual Studio 2022 Build Tools com C++, "C++ Clang tools" e "C++ CMake tools":' +
                  "`r`n    winget install Microsoft.VisualStudio.2022.BuildTools --override `"--quiet --wait --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Llvm.Clang --add Microsoft.VisualStudio.Component.VC.CMake.Project --includeRecommended`""
    }
    if ($falta) { throw ("Falta instalar:`r`n  - " + ($falta -join "`r`n  - ")) }
    # report 1034: o Python escolhido, não o "python" solto do PATH (que podia ser o da Microsoft Store em
    # C:\Program Files\WindowsApps, que não roda direto: "Access is denied")
    SemExcecao { & $py -c "import Crypto" 2>$null }
    # o pycryptodome é só o AES mais rápido: sem ele (sem pip, ou as DLLs bloqueadas pelo Controle Inteligente de
    # Aplicativos, reports 331/334/336) as ferramentas usam o AES do Windows
    if ($LASTEXITCODE -ne 0) {
        $null = SemExcecao { cmd /c "`"$py`" -m pip install --user pycryptodome >> `"$LOG`" 2>&1" }
        if ($LASTEXITCODE -ne 0) { Msg 'pycryptodome não instalado; as ferramentas usam o AES do Windows' }
    }
    $ff = Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME"
    # report 1022 (09/11): o include estava lá e o bin não (DLLs levadas, provavelmente pelo antivírus); a conferência
    # do começo derrubava a marca, mas aqui só se olhava o include, a etapa passava sem baixar e a cópia das DLLs
    # quebrava na etapa 7. Faltando qualquer um dos dois, a pasta parcial sai e o FFmpeg vem inteiro de novo.
    if (-not (Test-Path "$ff\include\libavcodec") -or -not (Test-Path "$ff\bin\*.dll") -or -not (Test-Path "$ff\lib\avcodec.lib")) {
        if (Test-Path -LiteralPath $ff) { Remove-Item -LiteralPath $ff -Recurse -Force -ErrorAction SilentlyContinue }
        Msg "baixando o FFmpeg 9 (LGPL)"
        New-Item -ItemType Directory -Force (Join-Path $R 'dl\ffmpeg9') | Out-Null
        $zip = Join-Path $R "dl\$FFMPEG_NOME.zip"
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        # report 53 do launcher: o zip chegou cortado ("End of Central Directory record could not be found") e a
        # geração parou; pelo Baixar (curl com novas tentativas, que acusa download incompleto) e, se o zip ainda
        # não abrir, apaga e baixa mais uma vez
        for ($vez = 1; ; $vez++) {
            $doEspelho = $false
            try {
                Baixar $FFMPEG_ESPELHO $zip
                if ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLower() -ne $FFMPEG_ESPELHO_SHA) { throw 'sha256 diferente' }
                $doEspelho = $true
            } catch {
                Msg "a cópia do FFmpeg no servidor não veio ($($_.Exception.Message)); baixando do GitHub"
                Remove-Item $zip -ErrorAction SilentlyContinue
            }
            if (-not $doEspelho) { Baixar $FFMPEG_URL $zip }
            try { Expand-Archive -Path $zip -DestinationPath (Join-Path $R 'dl\ffmpeg9') -Force; break }
            catch {
                Remove-Item $zip -ErrorAction SilentlyContinue
                # reports 632/637 (01/11): "chegou incompleto" numa pasta funda -- o zip estava inteiro (o sha256 do
                # espelho bateu) e quem falhou foi a extração: o arquivo mais fundo do FFmpeg tem 88 caracteres depois
                # de dl\ffmpeg9\, e o Windows para em 260
                $longo = (Join-Path $R 'dl\ffmpeg9').Length + 89
                if ($longo -ge 260 -or $_.Exception -is [IO.PathTooLongException]) {
                    throw ("o FFmpeg baixou inteiro, mas não coube na pasta do jogo: o caminho dela é longo demais para o " +
                           "Windows ($($R.Length) caracteres em $R). Instale o jogo numa pasta curta, como C:\OtavixPorts, " +
                           "e gere de novo.")
                }
                if ($doEspelho) {
                    throw ("o FFmpeg baixou inteiro (conferido), mas não foi extraído: $($_.Exception.Message). Confira o " +
                           "espaço livre no disco e se o antivírus não está bloqueando a pasta do jogo, e gere de novo.")
                }
                if ($vez -ge 2) {
                    throw ("o FFmpeg chegou incompleto ou corrompido duas vezes ($FFMPEG_URL). Confira a internet " +
                           "e se o antivírus não está bloqueando o download, e gere de novo.")
                }
                Msg 'o FFmpeg chegou incompleto; baixando de novo'
            }
        }
        # report 714 (02/11): apagar o zip deu acesso negado (antivírus com o arquivo preso) e a geração parou; o
        # FFmpeg já está extraído, então o zip que sobrar não atrapalha
        Remove-Item $zip -ErrorAction SilentlyContinue
        if (-not (Test-Path "$ff\bin\*.dll") -or -not (Test-Path "$ff\lib\avcodec.lib")) {
            throw ("o FFmpeg foi extraído, mas as DLLs dele (pasta $ff\bin) sumiram logo em seguida. Quase sempre é o " +
                   "antivírus: libere a pasta do jogo nele e gere de novo.")
        }
    }
}
$VS = Achar-VS
# Reports 363, 366 e 378 (29/10): a etapa 1 estava marcada como feita, mas não havia nenhum Visual Studio com o C++
# completo (no 366 só um VS 2026 Enterprise sem as ferramentas de C++, que a checagem do launcher aceitava; no 378
# nenhum), e a geração parava pedindo "-Refazer", que o jogador não tem como dar. Agora a marca da etapa 1 sai e o
# gerador instala ele mesmo o Build Tools 2022 com C++ e Clang pelo winget (o mesmo do botão do launcher; o Windows
# pede a permissão de administrador), e procura de novo.
if (-not $VS) {
    Remove-Item -LiteralPath (Join-Path $OUT '1_ferramentas.ok') -Force -ErrorAction SilentlyContinue
    # reports 521/530: um Build Tools já instalado sem o Clang (ou sem o CMake) não muda com o "winget install", que
    # vê o pacote instalado e não faz nada; o instalador do próprio VS acrescenta os componentes nessa instalação
    $inst = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\setup.exe"
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if ((Test-Path $inst) -and (Test-Path $vswhere)) {
        $comC = @(& $vswhere -all -products * -format json | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object {
            Test-Path (Join-Path $_.installationPath 'VC\Auxiliary\Build\vcvars64.bat') }) |
            Sort-Object @{ Expression = { if ("$($_.installationVersion)" -like '17.*') { 0 } else { 1 } } } | Select-Object -First 1
        if ($comC) {
            Msg "o Visual Studio em $($comC.installationPath) está sem o C++ Clang tools: instalando o componente (alguns minutos; o Windows pede permissão)"
            Instalar-ComponenteVS $inst @('Microsoft.VisualStudio.Component.VC.Llvm.Clang', 'Microsoft.VisualStudio.Component.VC.CMake.Project') $comC.installationPath
            $VS = Achar-VS
        }
    }
    $wg = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $VS -and $wg) {
        Msg 'nenhum Visual Studio com C++ e Clang completos: instalando o Visual Studio 2022 Build Tools (alguns GB; o Windows pede permissão)'
        $null = SemExcecao { cmd /c ('winget install -e --id Microsoft.VisualStudio.2022.BuildTools --accept-package-agreements --accept-source-agreements ' +
            '--override "--passive --wait --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Llvm.Clang ' +
            "--add Microsoft.VisualStudio.Component.VC.CMake.Project --includeRecommended`" >> `"$(Join-Path $OUT 'vs_instala.log')`" 2>&1") }
        $VS = Achar-VS
    }
    if (-not $VS) {
        throw ('falta o Visual Studio 2022 Build Tools com C++ e "C++ Clang tools" (um Visual Studio 2026 ou Enterprise ' +
               'sem as ferramentas de C++ não serve). No launcher, abra o God of War: Ascension e clique em Instalar no ' +
               'item do Visual Studio, ou rode num terminal: winget install -e --id Microsoft.VisualStudio.2022.BuildTools ' +
               '--override "--passive --wait --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Llvm.Clang ' +
               '--add Microsoft.VisualStudio.Component.VC.CMake.Project --includeRecommended". Depois gere de novo.')
    }
    Msg "Visual Studio: $VS"
}

# O processador: o jogo é compilado no mínimo para x86-64-v3 (AVX2, FMA, BMI2). Report 40: um Xeon E3-1230 V2 (Ivy
# Bridge, só AVX) gerou o jogo inteiro, e ele fechou ao abrir com 0xC000001D (instrução ilegal). Sem essas instruções,
# o gerador para aqui, antes de minutos de geração, e diz por quê. O clang diz o que o processador tem, como na escolha
# da build (-march=native); GOWA_TESTE_MARCH troca o native nos testes. Sem resposta do clang, segue.
$script:SemAvx2 = $false
function Conferir-Processador {
    $march = if ($env:GOWA_TESTE_MARCH) { $env:GOWA_TESTE_MARCH } else { 'native' }
    $def = (cmd /c "echo.| `"$(Join-Path $VS 'VC\Tools\Llvm\x64\bin\clang.exe')`" -march=$march -dM -E -x c - 2>nul") -join "`n"
    if (-not $def -or ($def -match '__AVX2__' -and $def -match '__FMA__' -and $def -match '__BMI2__')) { return }
    # report 739 (i7-3770): o Windows devolveu o processador sem nome, e o .Trim() num nulo parava o gerador antes da mensagem
    $nome = "$((Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).Name)".Trim()
    if (-not $nome) { $nome = 'sem nome no Windows' }
    # Reports 1138/1139/1141 (13/11): um Ryzen 7 3750H (tem SSE4.2 e AVX2) parou aqui com "não tem nem SSE4.2" -- o
    # clang respondeu, mas sem as instruções do processador. O Windows também diz o que o processador tem e o sistema
    # liga (IsProcessorFeaturePresent: 38 = SSE4.2, 40 = AVX2; Windows antigo responde não para o que não conhece, e
    # aí vale só o clang). Quando o Windows diz que tem, vale o Windows: a build portátil é x86-64-v3 fixo, não native.
    $so42 = $false; $soAvx2 = $false
    if (-not ('CpuOtavix' -as [type])) { try { Add-Type -ErrorAction Stop @"
using System.Runtime.InteropServices;
public static class CpuOtavix {
  [DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint recurso);
}
"@ } catch { } }
    if ('CpuOtavix' -as [type]) {
        try { $so42 = [CpuOtavix]::IsProcessorFeaturePresent(38); $soAvx2 = [CpuOtavix]::IsProcessorFeaturePresent(40) } catch { }
    }
    if ($soAvx2) {
        Msg "processador: o clang não viu o AVX2 deste processador ($nome), mas o Windows diz que ele tem; segue a build normal"
        return
    }
    # 11/11 (pedido do usuário; reports 1086/1087/1095/1097, i5-2500 e i5-2500S): sem AVX2, mas com SSE4.2 e POPCNT
    # (Intel Core i de 1ª geração em diante, como Sandy e Ivy Bridge; AMD FX), a build compatível (x86-64-v2): o mesmo
    # jogo sem AVX2/FMA, sem os atalhos do EDGE em AVX2 -- roda, mas bem mais devagar (no PC de testes, um terço dos fps)
    if (($def -match '__SSE4_2__' -and $def -match '__POPCNT__') -or $so42) {
        $script:SemAvx2 = $true
        Msg ("AVISO: o seu processador ($nome) não tem AVX2: o jogo vai ser gerado na versão compatível, que roda em " +
             'processadores mais antigos, mas bem mais devagar (no mesmo PC, cerca de um terço dos fps da versão normal; ' +
             'num processador de 4 núcleos dessa época, espere poucos fps)')
        return
    }
    throw ("o seu processador ($nome) não tem nem SSE4.2, o mínimo do port mesmo na versão compatível: Intel Core i " +
           'de 1ª geração (2008) em diante, ou AMD FX / Ryzen. Os Phenom II e Athlon II não têm SSE4.2.')
}
Conferir-Processador

# Reports 1090/1091/1113/1115/1116/1118 (11-12/11): o Controle Inteligente de Aplicativos do Windows 11 (Smart App
# Control) só deixa rodar programas com assinatura digital ou já conhecidos pela Microsoft. Os programas da engine não
# têm assinatura, e o gowa.exe é compilado no PC de cada um a partir do próprio jogo (um programa novo em cada PC, que
# o Windows nunca conhece) -- não há como gerar nem jogar com ele LIGADO (estado 1 no registro). O gerador para aqui,
# antes de baixar e gerar, e diz o que fazer; em avaliação (estado 2) o Windows ainda não bloqueia: só avisa.
# GOWA_IGNORAR_CI=1 pula a conferência.
function Conferir-ControleInteligente {
    if ($env:GOWA_IGNORAR_CI -eq '1') { return }
    $estado = $null
    try {
        $estado = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name VerifiedAndReputablePolicyState `
                   -ErrorAction Stop).VerifiedAndReputablePolicyState
    } catch { return }
    if ($estado -eq 1) {
        throw ('o Controle Inteligente de Aplicativos do Windows está ligado, e ele bloqueia o gerador e o próprio jogo: ' +
               'só deixa rodar programas com assinatura digital ou já conhecidos pela Microsoft, e o jogo é compilado ' +
               'aqui no seu PC, a partir do seu jogo (um programa novo, que o Windows nunca viu). Com ele ligado não há ' +
               'como gerar nem jogar. Em Segurança do Windows > Controle de aplicativos e navegador > Controle ' +
               'Inteligente de Aplicativos, deixe Desativado e gere de novo. Atenção: depois de desligado, o Windows só ' +
               'deixa ligar de novo reinstalando o sistema.')
    }
    if ($estado -eq 2) {
        Msg ('AVISO: o Controle Inteligente de Aplicativos do Windows está em avaliação. Se o Windows passar a ligá-lo, ' +
             'ele vai bloquear o gerador e o jogo (programas sem assinatura digital); aí, só desativando em Segurança ' +
             'do Windows > Controle de aplicativos e navegador.')
    }
}
Conferir-ControleInteligente

# Report 1114 (12/11): a pasta do port numa unidade de rede (\\servidor\pasta): o cmd do Windows não usa caminho de rede
# como pasta atual, e o teste do compilador do CMake falha ("FAILED: cmTC_....exe") no fim de minutos de geração. O
# gerador para aqui e pede um disco do PC (uma letra de unidade mapeada para a rede funciona com o cmd, mas fica lenta).
function Conferir-PastaLocal {
    if (-not "$R".StartsWith('\\')) { return }
    throw ("a pasta do port está numa pasta de rede ($R), e o compilador do Windows não gera o jogo ali. Copie a " +
           'pasta gow-ascension inteira para um disco do próprio PC (por exemplo C:\Jogos\gow-ascension) e gere de novo.')
}
Conferir-PastaLocal

# ---------------------------------------------------------------------------- a engine (pacote compilado)
# O pacote vai para engine\ (lib, include, bin com o tradutor, cmake) e o SHA-256 do .zip instalado fica em
# engine\pacote.sha256. Pacote novo (outra versão, ou -Engine com outro .zip): reinstala e refaz da etapa 3 em diante
# (a libsre, o PPU e as SPUs são traduzidos pelo tradutor do pacote, e o jogo é compilado contra ele). Pasta engine
# apagada ou com arquivo faltando (antivírus): reinstala; com o mesmo pacote, a tradução continua valendo.
$marcaPacote = Join-Path $ENG 'pacote.sha256'
if ($Engine) {
    # report 818 e afins: o caminho como o jogador o deu; um .zip que não existe para aqui, dizendo qual
    if (-not (Test-Path -LiteralPath $Engine -PathType Leaf)) { throw "o pacote da engine $Engine não existe" }
    $Engine = (Resolve-Path -LiteralPath $Engine).ProviderPath
    $ENGINE_SHA = (Get-FileHash -LiteralPath $Engine -Algorithm SHA256).Hash.ToLower()
    Msg "engine: pacote local $Engine"
}
function Engine-Inteira {
    $man = Join-Path $ENG 'manifesto.json'
    if (-not (Test-Path -LiteralPath $man) -or -not (Test-Path -LiteralPath $marcaPacote)) { return $false }
    if ((Get-Content -LiteralPath $marcaPacote -Raw).Trim() -ne $ENGINE_SHA) { return $false }
    return (@(Conferir-Engine $ENG).Count -eq 0)
}
# os arquivos de uma pasta da engine que não batem com o manifesto dela (nomes; vazio = tudo certo)
function Conferir-Engine([string]$pasta) {
    $m = Get-Content -LiteralPath (Join-Path $pasta 'manifesto.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $ruins = @()
    foreach ($a in $m.arquivos.PSObject.Properties) {
        $f = Join-Path $pasta ($a.Name -replace '/', '\')
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { $ruins += "$($a.Name) (falta)" }
        elseif ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower() -ne $a.Value) { $ruins += "$($a.Name) (diferente)" }
    }
    return $ruins
}
$marcaEng = Join-Path $OUT '1_engine.ok'
if ((Test-Path -LiteralPath $marcaEng) -and -not (Engine-Inteira)) {
    Msg '1_engine: o pacote da engine mudou ou não está inteiro; instalando de novo'
    # reports 1435-1441: o mesmo pacote, com arquivos que somem ou mudam entre uma geração e outra (antivírus): o
    # nome deles vai para o log do launcher
    $mesmo = (Test-Path -LiteralPath $marcaPacote) -and (Get-Content -LiteralPath $marcaPacote -Raw).Trim() -eq $ENGINE_SHA
    if ($mesmo -and (Test-Path -LiteralPath (Join-Path $ENG 'manifesto.json'))) {
        $ruins = @(Conferir-Engine $ENG)
        if ($ruins.Count) {
            Msg (('1_engine: {0} arquivo(s) da engine sumiram ou mudaram desde a instalação ({1}); se isso se repetir, ' +
                  'é o antivírus mexendo na pasta engine') -f $ruins.Count, (($ruins | Select-Object -First 4) -join ', '))
        }
    }
    Remove-Item -LiteralPath $marcaEng -Force
}
Etapa '1_engine' {
    $antes = if (Test-Path -LiteralPath $marcaPacote) { (Get-Content -LiteralPath $marcaPacote -Raw).Trim() } else { '' }
    $zip = $Engine
    if (-not $zip) {
        $zip = Join-Path $R "dl\$ENGINE_NOME.zip"
        $ok = (Test-Path -LiteralPath $zip) -and (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower() -eq $ENGINE_SHA
        $falhas = @()
        foreach ($u in $ENGINE_URLS) {
            if ($ok) { break }
            Msg "baixando a Otavix Engine PS3 $ENGINE_VERSAO"
            try {
                Baixar $u $zip
                if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower() -eq $ENGINE_SHA) { $ok = $true }
                else { $falhas += "$u (sha256 diferente)"; Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue }
            } catch { $falhas += "$u ($($_.Exception.Message))" }
        }
        if (-not $ok) {
            throw ("não deu para baixar a Otavix Engine PS3 $ENGINE_VERSAO (" + ($falhas -join '; ') + "). Confira a internet " +
                   'e se o antivírus não está bloqueando o download, e gere de novo.')
        }
    }
    # extrai ao lado, confere cada arquivo pelo manifesto e só então troca a pasta engine
    # report 1307 (17/11): "Access denied" em engine.novo\bin\d3dcompiler_47.dll -- sobra de uma tentativa anterior
    # que o rmdir não conseguiu apagar (arquivo preso pelo antivírus ou por um programa da engine ainda aberto), e a
    # extração por cima dela parava. Agora a extração vai para uma pasta que não existe (engine.novo, engine.novo.2,
    # ...) e é tentada de novo depois de alguns segundos.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $novo = $null; $erroExt = $null
    foreach ($t in 1..3) {
        foreach ($nome in @('engine.novo', 'engine.novo.2', 'engine.novo.3')) {
            $c = Join-Path $R $nome
            if (Test-Path -LiteralPath $c) { SemExcecao { cmd /c "rmdir /s /q `"$c`" 2>&1" } | Out-Null }
            if (-not (Test-Path -LiteralPath $c)) { $novo = $c; break }
        }
        if (-not $novo) { $erroExt = 'as pastas engine.novo de tentativas anteriores não puderam ser apagadas'; Start-Sleep -Seconds 3; continue }
        try { [IO.Compression.ZipFile]::ExtractToDirectory($zip, $novo); $erroExt = $null; break }
        catch {
            $erroExt = $_.Exception.Message
            Msg "a extração da engine falhou ($erroExt); tentando de novo em 3 s ($t de 3)"
            $novo = $null
            Start-Sleep -Seconds 3
        }
    }
    if ($erroExt) {
        throw ("o pacote da engine não abriu ($zip): $erroExt. Feche o jogo e outros programas que estejam usando a pasta " +
               "$R, libere essa pasta no antivírus e gere de novo.")
    }
    $ruins = @(Conferir-Engine $novo)
    if ($ruins) {
        throw ("o pacote da engine foi extraído, mas $($ruins.Count) arquivo(s) não conferem com o manifesto: " +
               (($ruins | Select-Object -First 5) -join '; ') + '. Se o antivírus removeu ou bloqueou algum .exe da ' +
               "pasta $novo, libere a pasta do jogo no antivírus e gere de novo.")
    }
    $idAntes = Id-Tradutor $ENG
    if (Test-Path -LiteralPath $ENG) {
        # report 1336 (18/11): a troca parava na primeira tentativa, sem dizer quem segurava a pasta. Agora são três
        # tentativas; um programa da própria engine que ficou aberto de uma geração anterior (engine\bin) é fechado, e
        # se ainda assim não der, a mensagem diz quais programas estão abertos na pasta do jogo.
        foreach ($t in 1..3) {
            SemExcecao { cmd /c "rmdir /s /q `"$ENG`" 2>&1" } | Out-Null
            if (-not (Test-Path -LiteralPath $ENG)) { break }
            foreach ($p in @(Processos-Na-Pasta $ENG)) {
                Msg "fechando $($p.Name).exe, um programa da engine que ficou aberto de uma geração anterior"
                SemExcecao { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } | Out-Null
            }
            if ($t -lt 3) { Msg "a pasta da engine antiga ainda está em uso; tentando de novo em 3 s ($t de 3)"; Start-Sleep -Seconds 3 }
        }
        if (Test-Path -LiteralPath $ENG) {
            $abertos = @(Processos-Na-Pasta $R | ForEach-Object { "$($_.Name).exe" } | Select-Object -Unique)
            $quem = if ($abertos) { " Programas abertos nessa pasta agora: $($abertos -join ', ')." } else { '' }
            throw ("não deu para trocar a pasta ${ENG}: algum arquivo dela está em uso.$quem Feche o jogo, feche janelas do " +
                   'Explorador ou do terminal abertas nessa pasta, libere a pasta do jogo no antivírus e gere de novo. ' +
                   'Se continuar, reinicie o computador e gere de novo.')
        }
    }
    Move-Item -LiteralPath $novo -Destination $ENG
    [IO.File]::WriteAllText($marcaPacote, $ENGINE_SHA, (New-Object Text.UTF8Encoding $false))
    $ver = (Get-Content -LiteralPath (Join-Path $ENG 'manifesto.json') -Raw -Encoding UTF8 | ConvertFrom-Json).versao
    Anotar $LOG "engine $ver instalada em $ENG (sha256 $ENGINE_SHA)"
    if ($antes -ne $ENGINE_SHA) {
        # pacote novo: a tradução e a compilação são do tradutor e do runtime dele. 12/11: com o MESMO tradutor
        # (tradutor_sha256 igual nas duas engines) a tradução continua valendo e só o jogo é recompilado com o runtime novo
        $idDepois = Id-Tradutor $ENG
        $soCompilar = $idAntes -like 'tradutor *' -and $idAntes -eq $idDepois
        $de = if ($soCompilar) { 6 } else { 3 }
        $refazer = @(Get-ChildItem -LiteralPath $OUT -Filter '*.ok' -ErrorAction SilentlyContinue |
                     Where-Object { $_.Name -match '^(\d+)_' -and [int]$matches[1] -ge $de })
        if ($refazer) {
            if ($soCompilar) { Msg "engine $ver nova com o mesmo tradutor: só o jogo será recompilado (a tradução continua valendo)" }
            else { Msg "engine $ver nova: a libsre, o PPU e as SPUs serão traduzidos de novo e o jogo recompilado" }
            $refazer | Remove-Item -Force
        }
    }
}

# ---------------------------------------------------------------------------- jogo
# a pasta do jogo: a que contém PS3_GAME\USRDIR, ou uma até dois níveis abaixo da escolhida
# Report 1177 (13/11): uma .iso que o tar do Windows não abre ("Can't initialize filter; unable to run program lzma":
# o começo do setor 0 de alguns discos de PS3 parece o cabeçalho de um .lzma, e o tar tenta descompactar em vez de
# ler a ISO). Plano B: o Windows monta a .iso (sem administrador, como o "Montar" do Explorer), confere a região no
# PARAM.SFO antes de copiar 35 GB e copia a raiz com o robocopy. Deixa $LASTEXITCODE = 0 quando deu certo.
function Extrair-IsoMontando([string]$iso, [string]$destino) {
    $iso = (Resolve-Path -LiteralPath $iso).ProviderPath
    Msg "o tar do Windows não abriu a .iso (tar $LASTEXITCODE); montando a imagem pelo Windows e copiando"
    $img = $null
    try { $img = Mount-DiskImage -ImagePath $iso -StorageType ISO -PassThru -ErrorAction Stop }
    catch { Msg "o Windows também não montou a .iso: $($_.Exception.Message)"; return }
    try {
        $letra = $null
        for ($k = 0; $k -lt 20 -and -not $letra; $k++) {
            $letra = ($img | Get-DiskImage | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
            if (-not $letra) { Start-Sleep -Milliseconds 500 }
        }
        if (-not $letra) { Msg 'o Windows montou a .iso mas não deu uma letra de unidade a ela'; return }
        $raiz = "${letra}:\"
        if (-not (Test-Path -LiteralPath (Join-Path $raiz 'PS3_GAME\USRDIR'))) {
            Msg "a .iso montada não tem PS3_GAME\USRDIR na raiz (uma .iso criptografada, como as da Redump, não serve)"; return
        }
        Conferir-Regiao (Join-Path $raiz 'PS3_GAME')   # outra região para aqui, antes da cópia
        Get-ChildItem -LiteralPath $destino -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        & robocopy $raiz $destino /E /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -ge 8) { Msg "a cópia da .iso montada falhou (robocopy $LASTEXITCODE)"; return }
        $global:LASTEXITCODE = 0
        Msg 'cópia da .iso montada: ok'
    } finally { SemExcecao { Dismount-DiskImage -ImagePath $iso -ErrorAction SilentlyContinue | Out-Null } }
}

function Achar-PS3Game([string]$raiz) {
    # report 818: uma pasta num drive que não existe mais (HD externo desligado): o Join-Path parava o gerador
    # com "Cannot find drive"; aqui ela é só "não achei", e o Achar-Disco explica ao jogador
    if (-not $raiz -or -not (Test-Path -LiteralPath $raiz)) { return $null }
    if (Test-Path -LiteralPath (Join-Path $raiz 'PS3_GAME\USRDIR') -PathType Container) { return $raiz }
    # a pasta escolhida já é o próprio PS3_GAME (com USRDIR dentro), ou o USRDIR dele: o disco é a pasta de cima
    # (um jogador escolheu "J:\JOGOS RPCS3\BCUS98232\PS3_GAME" e o gerador recusava toda vez)
    $nome = Split-Path -Leaf $raiz.TrimEnd('\')
    if ($nome -ieq 'PS3_GAME' -and (Test-Path -LiteralPath (Join-Path $raiz 'USRDIR') -PathType Container)) { return (Split-Path $raiz.TrimEnd('\')) }
    if ($nome -ieq 'USRDIR' -and (Split-Path -Leaf (Split-Path $raiz.TrimEnd('\'))) -ieq 'PS3_GAME') { return (Split-Path (Split-Path $raiz.TrimEnd('\'))) }
    # report 109: a pasta do RPCS3 (dev_hdd0, dev_bdvd, games...): o jogo de disco fica em games\<algo> ou em
    # dev_hdd0\disc\<id>, fundo demais para a busca geral; o BCUS98232 primeiro
    # report 394: o RPCS3 guarda onde está cada jogo de disco no games.yml ("BCUS98232: Y:/Jogos/GoW/"), que pode
    # ficar fora da pasta dele
    foreach ($yml in @('config\games.yml', 'games.yml')) {
        $arqYml = Join-Path $raiz $yml
        if (-not (Test-Path -LiteralPath $arqYml -PathType Leaf)) { continue }
        foreach ($l in [IO.File]::ReadAllLines($arqYml)) {
            if ($l -notmatch '^\s*(?:BCUS98232|BCES01741|BCES01742)\s*:\s*(.+?)\s*$') { continue }
            $dir = $Matches[1].Trim('"', "'") -replace '/', '\'
            if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'PS3_GAME\USRDIR') -PathType Container)) { return $dir.TrimEnd('\') }
        }
    }
    foreach ($sub in @('games', 'dev_hdd0\disc', 'dev_bdvd')) {
        $base = Join-Path $raiz $sub
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        if (Test-Path -LiteralPath (Join-Path $base 'PS3_GAME\USRDIR') -PathType Container) { return $base }
        $c = @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
               Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'PS3_GAME\USRDIR') -PathType Container })
        $c = @($c | Sort-Object { if ($_.Name -match 'BCUS98232|BCES0174[12]|Ascension') { 0 } else { 1 } })
        if ($c) { return $c[0].FullName }
    }
    # reports 1549/1551/1552 (30/11): a pasta escolhida era a raiz do drive; com outros jogos de PS3 nela, o primeiro
    # PS3_GAME achado podia ser o de outro jogo. O do Ascension (pelo TITLE_ID do PARAM.SFO) vem primeiro.
    # O vfs do port (a ligação que o gerador faz para o disco) não conta: achado de uma pasta acima do port, ele
    # viraria o disco de si mesmo (reports 1183/1184)
    $vfsPort = [IO.Path]::GetFullPath((Join-Path $R 'vfs')).TrimEnd('\') + '\'
    $ps = @(Get-ChildItem -LiteralPath $raiz -Directory -Recurse -Depth 3 -Filter PS3_GAME -ErrorAction SilentlyContinue |
            Where-Object { -not $_.FullName.StartsWith($vfsPort, [StringComparison]::OrdinalIgnoreCase) -and
                           (Test-Path -LiteralPath (Join-Path $_.FullName 'USRDIR') -PathType Container) })
    if ($ps) {
        $asc = @($ps | Where-Object { (Id-Disco $_.FullName) -match '^(BCUS98232|BCES0174[12])$' })
        return $(if ($asc) { $asc[0] } else { $ps[0] }).Parent.FullName
    }
    return $null
}
# o arquivo do disco (.iso/.7z/.zip/.rar) na pasta ou até $prof níveis abaixo: um só, ou, com vários, a única .iso
# (report 1077: a .iso e o .zip dela lado a lado). Partes 2+ de um .rar dividido e as pastas do launcher/port não contam.
function Arquivo-Do-Disco([string]$d, [int]$prof = 3) {
    $raizPort = [IO.Path]::GetFullPath($R).TrimEnd('\')
    $c = @(Get-ChildItem -LiteralPath $d -Recurse -Depth $prof -File -Force -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match '\.(7z|zip|rar|iso)$' -and $_.Name -notmatch '\.part0*([2-9]|[1-9]\d+)\.rar$' -and
                          -not $_.FullName.StartsWith($raizPort, [StringComparison]::OrdinalIgnoreCase) -and
                          $_.FullName -notmatch '\\Otavix[^\\]*\\' -and $_.Length -gt 100MB })
    if ($c.Count -eq 1) { return $c[0].FullName }
    # reports 1549/1551/1552 (30/11): vários jogos na pasta (a raiz de um drive): os com o nome do Ascension, se houver
    $nome = @($c | Where-Object { $_.Name -match 'Ascension|BCUS98232|BCES0174[12]' })
    if ($nome.Count -eq 1) { return $nome[0].FullName }
    if ($nome) { $c = $nome }
    $iso = @($c | Where-Object { $_.Extension -ieq '.iso' })
    if ($iso.Count -eq 1) { return $iso[0].FullName }
    return $null
}
# o que há numa pasta (e um nível abaixo), para a mensagem de "não achei o jogo"; sem a pasta do port, a lixeira e a
# pasta de sistema de uma raiz de drive
function Listar-Pasta([string]$d) {
    $raizPort = [IO.Path]::GetFullPath($R).TrimEnd('\')
    # report 1639 (13/12): "nada" também aparecia quando o Windows NEGAVA a leitura da pasta (antivírus, Acesso
    # controlado a pastas, permissão): o erro sumia no SilentlyContinue e a pasta parecia vazia
    $errosLeitura = $null
    $dentro = @(Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue -ErrorVariable errosLeitura |
                Where-Object { $_.Name -notin @('$RECYCLE.BIN', 'System Volume Information') -and
                               $_.FullName.TrimEnd('\') -ine $raizPort } | Select-Object -First 8 | ForEach-Object {
        if ($_.PSIsContainer) {
            $sub = @(Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue | Select-Object -First 4 | ForEach-Object Name)
            "$($_.Name)\ [$(if ($sub) { $sub -join ', ' } else { 'vazia' })]"
        } else { "$($_.Name) ($([math]::Round($_.Length / 1MB)) MB)" } })
    if ($dentro) { $dentro -join ', ' }
    elseif ($errosLeitura) {
        "nada que eu consiga ler: o Windows negou a leitura dessa pasta ($($errosLeitura[0].Exception.Message.Trim().TrimEnd('.'))). " +
        'Confira se o antivírus ou o Acesso controlado a pastas do Windows está bloqueando o launcher, ou copie o jogo para outra pasta'
    }
    else { 'nada, a pasta está vazia' }
}
# o disco também pode vir compactado: extrai uma vez para disco\ (o tar do Windows lê 7z, zip, rar e iso)
# Report 1464 (24/11): a versão digital da PSN (NPUA80918 nos EUA; NPEA, NPJA... nas outras regiões) não tem PS3_GAME:
# instalada, a pasta do jogo é a própria NPxx00000 (com USRDIR e os arquivos cifrados pela licença da conta), e ela vem
# num .pkg com o .rap e .edat. O port não a suporta, e o jogador só ouvia "não achei o jogo". O TITLE_ID vem do PARAM.SFO
# da pasta escolhida ou de até três níveis abaixo (o RPCS3 inteiro: dev_hdd0\game\NPUA80918; o do Ascension: NPUA80918
# ou o título com "Ascension"), do nome da própria pasta ou de um .pkg, .rap ou .edat. NPWR é o código de troféus, não um jogo. Vazio se não é a versão digital.
function Versao-Digital([string]$d) {
    $re = 'NP(?!WR)[A-Z]{2}\d{5}'
    try {
        if (Test-Path -LiteralPath $d -PathType Leaf) {
            $n = Split-Path -Leaf $d
            if ($n -match '\.(pkg|rap|edat)$' -and $n -match "($re)") { return $Matches[1] }
            return ''
        }
        if (-not (Test-Path -LiteralPath $d -PathType Container)) { return '' }
        $sfos = @(Get-ChildItem -LiteralPath $d -Recurse -Depth 3 -File -Filter PARAM.SFO -Force -ErrorAction SilentlyContinue | Select-Object -First 16)
        foreach ($s in $sfos) {
            $c = Ler-Sfo $s.FullName
            $id = [string]$c['TITLE_ID']
            if ($id -match "^$re$" -and ($id -eq 'NPUA80918' -or [string]$c['TITLE'] -match 'Ascension')) { return $id }
        }
        $nome = Split-Path -Leaf ([IO.Path]::GetFullPath($d).TrimEnd('\'))
        if ($nome -match "^($re)$") { return $Matches[1] }
        $ids = @(Get-ChildItem -LiteralPath $d -Recurse -Depth 1 -File -Force -ErrorAction SilentlyContinue |
                 Where-Object { $_.Extension -match '^\.(pkg|rap|edat)$' -and $_.Name -match $re } |
                 ForEach-Object { [void]($_.Name -match "($re)"); $Matches[1] } | Sort-Object -Unique)
        if ($ids -contains 'NPUA80918') { return 'NPUA80918' }
        if ($ids.Count -gt 0) { return $ids[0] }
    } catch { }
    ''
}
function Texto-Digital([string]$id) {
    ("esta é a versão digital da PSN do God of War: Ascension ($id), que o port não suporta: ele funciona só com as " +
     'versões em disco, a americana (BCUS98232) e as europeias (BCES01741 e BCES01742). No launcher, clique em ' +
     '"Escolher o disco de novo" e escolha a cópia de um desses discos (a pasta com PS3_GAME ou o arquivo .iso, .7z, ' +
     ".zip ou .rar). | EN: this is the PSN digital version of God of War: Ascension ($id), which the port does not " +
     'support: it only works with the disc versions, BCUS98232 (USA) and BCES01741 or BCES01742 (Europe). | ES: esta ' +
     "es la versión digital de PSN de God of War: Ascension ($id), que el port no admite: solo funciona con las " +
     'versiones en disco, BCUS98232 (EE. UU.) y BCES01741 o BCES01742 (Europa).')
}
# Report 1634 (12/12): o jogador escolheu a .iso de instalação do Ubuntu e só ouviu "pouco espaço para extrair", porque
# a checagem de espaço vinha antes de qualquer olhada no conteúdo. Agora o arquivo é listado antes (o tar só lê o
# índice, sem extrair): sem PS3_GAME e sem uma .iso dentro, não é o disco do jogo. Se o tar não consegue listar (uma
# .iso que só abre montando, um .7z com senha), segue como antes e a extração diz o que houve.
function Conferir-Conteudo-Arquivo([string]$d) {
    $lista = @(SemExcecao { & "$env:SystemRoot\System32\tar.exe" -tf $d 2>$null })
    if ($LASTEXITCODE -ne 0 -or $lista.Count -eq 0) { return }
    if (@($lista | Where-Object { $_ -match '(^|[/\\])PS3_GAME([/\\]|$)' -or $_ -match '\.iso$' }).Count -gt 0) { return }
    $exemplo = (@($lista | Select-Object -First 4) -join ', ')
    throw ("o arquivo escolhido não é o disco do God of War: Ascension: dentro de $d não há a pasta PS3_GAME (ele " +
           "começa com: $exemplo). No launcher, clique em `"Escolher o disco de novo`" e escolha a cópia do disco " +
           '(BCUS98232, BCES01741 ou BCES01742): a pasta com PS3_GAME ou o arquivo .iso decriptado, .7z, .zip ou .rar. | ' +
           'EN: the chosen file is not the God of War: Ascension disc (there is no PS3_GAME folder inside). Pick the disc ' +
           'copy again in the launcher. | ES: el archivo elegido no es el disco de God of War: Ascension (no tiene la ' +
           'carpeta PS3_GAME). Elige de nuevo la copia del disco en el launcher.')
}
# A cópia que o próprio gerador extraiu em disco\ (de um .iso/.7z/.zip/.rar) ainda serve? Report 1689 (26/12): bastava
# haver um PS3_GAME\USRDIR ali para ela ser reaproveitada, e uma extração interrompida no meio, ou de um arquivo ruim,
# voltava a cada geração, mesmo com outro arquivo escolhido. Devolve o motivo ('' = serve).
function Apagar-Extracao([string]$pasta) {
    SemExcecao { cmd /c "rmdir /s /q `"$pasta`" 2>&1" } | Out-Null
    if (Test-Path -LiteralPath $pasta) { throw "não deu para apagar $pasta (algum programa está usando essa pasta?). Feche o jogo e gere de novo, ou apague essa pasta." }
}
function Motivo-Extracao([string]$ps3game) {
    $id = Id-Disco $ps3game
    if ($id -and -not $VERSOES.Contains($id)) { return 'é de outra versão do jogo' }
    Usar-Versao $(if ($id) { $id } else { 'BCUS98232' })
    try { Conferir-Arquivos $ps3game } catch { return "tem problema ($($_.Exception.Message))" }
    return ''
}
function Achar-Disco([string]$d) {
    # report 818: o disco salvo está num drive que não está conectado agora (HD externo, pendrive, drive virtual)
    $q = if ($d -match '^([A-Za-z]:)') { $Matches[1] } else { $null }
    if ($q -and -not (Test-Path -LiteralPath "$q\")) {
        throw ("o disco do jogo está em $d, mas a unidade $q não está conectada agora. Conecte o HD/pendrive dessa " +
               'unidade (ou monte de novo o drive virtual) e gere de novo, ou escolha o disco em outro lugar em ' +
               '"Escolher o disco de novo".')
    }
    # reports 1183/1184 (13/11): o disco salvo era o vfs do próprio port. O vfs\PS3_GAME é a ligação que o gerador
    # faz para o disco, nunca a origem: segue a ligação até a pasta real e, se ela não tiver mais o jogo, tenta a
    # extração do gerador (pasta disco do port); sem jogo em nenhuma das duas, o Achar-PS3Game abaixo falha e a
    # mensagem diz o que está faltando
    try {
        $vfsPort = [IO.Path]::GetFullPath((Join-Path $R 'vfs')).TrimEnd('\')
        $dCheio = [IO.Path]::GetFullPath($d).TrimEnd('\')
        if ($dCheio -ieq $vfsPort -or $dCheio.StartsWith($vfsPort + '\', [StringComparison]::OrdinalIgnoreCase)) {
            Msg "o disco salvo é a pasta vfs do próprio port ($d), que só liga ao disco; procurando o jogo de verdade"
            $realPg = Destino-Real (Join-Path $vfsPort 'PS3_GAME')
            if ($realPg -and (Test-Path -LiteralPath (Join-Path $realPg 'USRDIR') -PathType Container) -and
                [IO.Path]::GetFullPath($realPg).TrimEnd('\') -ine (Join-Path $vfsPort 'PS3_GAME')) {
                Msg "usando o disco ligado: $(Split-Path $realPg)"
                return (Split-Path $realPg)
            }
            $ext = Achar-PS3Game (Join-Path $R 'disco\jogo_extraido')
            if (-not $ext) { $ext = Achar-PS3Game (Join-Path $R 'disco') }
            if ($ext) { Msg "usando a extração do gerador: $ext"; return $ext }
        }
    } catch { }
    if (Test-Path -LiteralPath $d -PathType Leaf) {
        $npid = Versao-Digital $d
        if ($npid) { throw (Texto-Digital $npid) }
        if ($d -notmatch '\.(7z|zip|rar|iso)$') { throw "o disco tem que ser a pasta com PS3_GAME ou um arquivo .7z, .zip, .rar ou .iso ($d)" }
        $dx = Join-Path $R 'disco'
        # a extração vai para uma pasta provisória e só vira disco\jogo_extraido inteira (o mesmo cuidado do launcher):
        # fechada no meio, a sobra nunca passa por uma cópia pronta. O gerador só apaga estas duas pastas, que são dele:
        # qualquer outro PS3_GAME dentro de disco\ pode ser a única cópia do jogador
        $dj = Join-Path $dx 'jogo_extraido'; $dt = Join-Path $dx '_extraindo_gerador'
        $dCheio = [IO.Path]::GetFullPath($d)
        foreach ($p in @($dj, $dt)) {
            if ($dCheio.StartsWith([IO.Path]::GetFullPath($p) + '\', [StringComparison]::OrdinalIgnoreCase)) {
                throw "o arquivo escolhido está em $p, uma pasta que o gerador apaga e refaz. Mova o arquivo para outra pasta e escolha-o de novo."
            }
        }
        if (Test-Path -LiteralPath $dt) {
            Msg 'a extração anterior parou no meio: apagando a sobra e extraindo de novo'
            Apagar-Extracao $dt
        }
        $achou = $null; $refazer = $false
        $a = Achar-PS3Game $dj
        if ($a) {
            $m = Motivo-Extracao (Join-Path $a 'PS3_GAME')
            if (-not $m) { $achou = $a } else { $refazer = $true; Msg "a extração que o gerador fez em $a $m; o arquivo escolhido será extraído de novo" }
        }
        if (-not $achou -and (Test-Path -LiteralPath $dx)) {
            $outros = @(Get-Item -LiteralPath (Join-Path $dx 'PS3_GAME') -Force -ErrorAction SilentlyContinue) +
                      @(Get-ChildItem -LiteralPath $dx -Directory -Force -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -notin @('PS3_GAME', 'jogo_extraido', '_extraindo_gerador') } |
                        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -Recurse -Depth 2 -Filter PS3_GAME -ErrorAction SilentlyContinue })
            foreach ($o in $outros) {
                if (-not (Test-Path -LiteralPath (Join-Path $o.FullName 'USRDIR') -PathType Container)) { continue }
                $m = Motivo-Extracao $o.FullName
                if (-not $m) { $achou = Split-Path $o.FullName; break }
                Msg "a cópia em $($o.FullName) $m; ela fica como está (o gerador não a apaga) e o arquivo escolhido será extraído"
            }
        }
        if ($achou) { Msg "usando a extração já feita em $achou" }
        if (-not $achou) {
            Conferir-Conteudo-Arquivo $d
            $precisa = [math]::Max(36GB, (Get-Item -LiteralPath $d).Length * 1.1)
            $livre = (Get-PSDrive -Name $R.Substring(0, 1)).Free
            # a extração antiga do gerador, ruim, só sai depois que a nova estiver inteira; antes disso, só se as duas não
            # couberem, apagá-la resolver e o arquivo escolhido abrir e ter o jogo dentro. Com o vfs em links físicos (sem junção), apagá-la não libera espaço
            if ($livre -lt $precisa) {
                $libera = 0
                $pgv = Get-Item -LiteralPath (Join-Path $R 'vfs\PS3_GAME') -Force -ErrorAction SilentlyContinue
                $lista = if ($refazer) { SemExcecao { & "$env:SystemRoot\System32\tar.exe" -tf $d 2>$null } }
                if ($refazer -and $LASTEXITCODE -eq 0 -and @($lista | Where-Object { $_ -match '(^|/)PS3_GAME/|\.iso$' }).Count -and
                    (-not $pgv -or $pgv.LinkType)) {
                    $libera = [int64](Get-ChildItem -LiteralPath $dj -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                }
                if (($livre + $libera) -lt $precisa) {
                    throw ("pouco espaço para extrair o disco: {0:N0} GB livres em {1}, e o jogo extraído ocupa uns 35 GB" -f ($livre / 1GB), $R.Substring(0, 2))
                }
                Msg "sem espaço para as duas: apagando antes a extração ruim em $dj"
                Apagar-Extracao $dj
            }
            Msg "extraindo $d para $dx (uns 35 GB; leva alguns minutos)"
            New-Item -ItemType Directory -Force $dt | Out-Null
            SemExcecao { & "$env:SystemRoot\System32\tar.exe" -xf $d -C $dt }
            if ($LASTEXITCODE -ne 0 -and $d -match '\.iso$') { Extrair-IsoMontando $d $dt }
            if ($LASTEXITCODE -ne 0) {
                $codTar = $LASTEXITCODE
                SemExcecao { cmd /c "rmdir /s /q `"$dt`" 2>&1" } | Out-Null
                # o tar do Windows não junta as partes de um .rar dividido (.part1.rar, .r00)
                $partes = if ($d -match '\.(part0*1\.rar|r00)$') { ' Ele é a 1a parte de um arquivo dividido: o tar do Windows não junta as partes.' } else { '' }
                throw "falhou a extração de $d (tar $codTar).$partes Extraia o arquivo com o 7-Zip ou o WinRAR numa pasta e escolha a pasta."
            }
            $achou = Achar-PS3Game $dt
            # um .7z/.zip com a .iso dentro: extrai a .iso também e apaga a intermediária
            if (-not $achou) {
                $iso = Get-ChildItem -LiteralPath $dt -Recurse -File -Filter *.iso -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($iso) {
                    Msg "extraindo $($iso.Name)"
                    SemExcecao { & "$env:SystemRoot\System32\tar.exe" -xf $iso.FullName -C $dt }
                    # numa pasta ao lado: o Extrair-IsoMontando esvazia o destino, e a .iso está em $dt
                    if ($LASTEXITCODE -ne 0) { New-Item -ItemType Directory -Force "$dt\iso" | Out-Null; Extrair-IsoMontando $iso.FullName "$dt\iso" }
                    if ($LASTEXITCODE -ne 0) {
                        $codTar = $LASTEXITCODE
                        SemExcecao { cmd /c "rmdir /s /q `"$dt`" 2>&1" } | Out-Null
                        throw "falhou a extração de $($iso.Name), que veio dentro de $d (tar $codTar)"
                    }
                    Remove-Item -LiteralPath $iso.FullName -Force
                    $achou = Achar-PS3Game $dt
                }
            }
            if (-not $achou) {
                $npid = Versao-Digital $dt
                SemExcecao { cmd /c "rmdir /s /q `"$dt`" 2>&1" } | Out-Null
                if ($npid) { throw (Texto-Digital $npid) }
            } else {
                $resto = $achou.Substring($dt.Length)
                if (Test-Path -LiteralPath $dj) { Apagar-Extracao $dj }
                for ($k = 1; ; $k++) {   # um antivírus pode segurar um arquivo recém-extraído por alguns segundos
                    try { [IO.Directory]::Move($dt, $dj); break }
                    catch { if ($k -ge 10) { throw "o disco foi extraído, mas não deu para renomear $dt para $dj ($($_.Exception.Message)). Gere de novo." }; Start-Sleep -Seconds 2 }
                }
                $achou = $dj + $resto
            }
        }
        if (-not $achou) { throw "não achei PS3_GAME\USRDIR dentro de $d (uma .iso criptografada, como as da Redump, não serve)" }
        return $achou
    }
    # reports 66/72: um .iso escolhido que não é arquivo nenhum (movido, renomeado, download por terminar, sem acesso):
    # com um só arquivo de disco na mesma pasta, é ele; senão, diz o que o Windows respondeu
    if ($d -match '\.(7z|zip|rar|iso)$' -and -not (Test-Path -LiteralPath $d -PathType Container)) {
        # report 435: um nome sem pasta deixava o Split-Path vazio e o Get-ChildItem parava com "A parameter cannot be
        # found that matches parameter name 'File'" (sem caminho ele não sabe que é uma pasta do disco)
        $pai = Split-Path $d
        if (-not $pai) { $pai = (Get-Location).ProviderPath }
        $outro = @()
        if ($pai -and [IO.Directory]::Exists($pai)) {
            $outro = @(try { [IO.Directory]::GetFiles($pai) | Where-Object { $_ -match '\.(7z|zip|rar|iso)$' } |
                             ForEach-Object { [IO.FileInfo]::new($_) } } catch { })
        }
        if ($outro.Count -eq 1) {
            Msg "o arquivo $d não existe; usando $($outro[0].FullName), o arquivo do jogo dessa pasta"
            return (Achar-Disco $outro[0].FullName)
        }
        $erro = try { [void][IO.File]::GetAttributes($d); 'sem acesso' } catch { $_.Exception.InnerException.Message }
        throw ("não consegui abrir o arquivo do jogo $d ($erro). Confira se ele ainda está nessa pasta com esse nome e " +
               'se o download terminou, e escolha-o de novo em "Escolher o disco de novo".')
    }
    # report 856: a pasta escolhida não existe (renomeada, movida, ou o nome chegou cortado: "...\PlayStation 3\God");
    # uma só pasta ao lado com esse começo de nome e o jogo dentro é ela
    if (-not [IO.Directory]::Exists($d)) {
        $pai = Split-Path $d
        $nome = Split-Path -Leaf $d
        $irmas = @()
        if ($pai -and $nome -and [IO.Directory]::Exists($pai)) {
            $irmas = @(Get-ChildItem -LiteralPath $pai -Directory -Force -ErrorAction SilentlyContinue |
                       Where-Object { $_.Name -like "$([WildcardPattern]::Escape($nome))*" } |
                       ForEach-Object { Achar-PS3Game $_.FullName } | Where-Object { $_ })
        }
        if ($irmas.Count -eq 1) {
            Msg "a pasta $d não existe; usando o jogo em $($irmas[0])"
            return $irmas[0]
        }
        throw ("a pasta do jogo $d não existe (foi movida ou renomeada?). No launcher, clique em `"Escolher o disco de " +
               'novo" e escolha a pasta onde o jogo está (a que tem PS3_GAME) ou o arquivo dele (.7z, .zip, .rar ou .iso).')
    }
    $achou = Achar-PS3Game $d
    if (-not $achou) {
        # o arquivo do disco nesta pasta ou até 3 níveis abaixo (reports 1072/1080/1081: a pasta do release dentro da
        # pasta escolhida, com o arquivo lá dentro)
        $arq = Arquivo-Do-Disco $d
        if ($arq) { Msg "usando o arquivo do jogo $arq"; return (Achar-Disco $arq) }
        $cheio0 = [IO.Path]::GetFullPath($d).TrimEnd('\')
        # report 1067: a pasta PS3_UPDATE do disco (a atualização do sistema do PS3 que vem nele, PS3UPDAT.PUP) não é o
        # jogo; o jogo é a pasta de cima
        if ((Split-Path -Leaf $cheio0) -ieq 'PS3_UPDATE') {
            $pai = Split-Path $cheio0
            $vizinho = if ($pai) { Achar-PS3Game $pai } else { $null }
            if ($vizinho) { Msg "a pasta escolhida é a PS3_UPDATE do disco (a atualização do sistema do PS3), não o jogo; usando o disco em $vizinho"; return $vizinho }
        }
        # report 1073: a pasta só com o README (ou outros textos) que veio com o arquivo; o arquivo do jogo costuma
        # estar na pasta de cima
        $soTexto = @(Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue |
                     Where-Object { $_.PSIsContainer -or $_.Extension -notmatch '^\.(txt|nfo|url|diz|sfv|md5|jpg|png|ini)$' }).Count -eq 0
        if ($soTexto) {
            $pai = Split-Path $cheio0
            if ($pai) {
                $vizinho = Achar-PS3Game $pai
                if ($vizinho) { Msg "a pasta escolhida só tem textos (README); usando o jogo em $vizinho"; return $vizinho }
                $arqPai = Arquivo-Do-Disco $pai 0
                if ($arqPai) { Msg "a pasta escolhida só tem textos (README); usando o arquivo do jogo $arqPai"; return (Achar-Disco $arqPai) }
            }
        }
        $rarPartes = @(Get-ChildItem -LiteralPath $d -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
                       Where-Object { $_.Name -match '\.(part0*1\.rar|r00|001)$' } | Select-Object -First 1)
        # a PS3_GAME there that is a link leading nowhere (moved, or a circle back to the port's vfs): said as it is
        $como = ''
        if (Test-Path -LiteralPath (Join-Path $d 'PS3_GAME')) {
            # reports 1183/1184 (13/11): o atalho leva a uma pasta PS3_GAME que existe mas está sem o USRDIR (os
            # arquivos do jogo): a extração ou a cópia ficou pela metade (falta de espaço, antivírus, pasta apagada).
            # Dizer isso, e, se a pasta é a extração que o próprio gerador fez (pasta disco do port), como refazê-la.
            $alvoPg = Destino-Real (Join-Path $d 'PS3_GAME')
            if ($alvoPg -and -not (Test-Path -LiteralPath (Join-Path $alvoPg 'USRDIR'))) {
                $dxPort = [IO.Path]::GetFullPath((Join-Path $R 'disco')).TrimEnd('\')
                $como = " (o PS3_GAME de lá leva a $alvoPg, que existe mas está SEM a pasta USRDIR, onde ficam os arquivos do jogo: a extração ou a cópia do jogo ficou incompleta"
                if ([IO.Path]::GetFullPath($alvoPg).StartsWith($dxPort + '\', [StringComparison]::OrdinalIgnoreCase)) {
                    $como += ". Essa é a extração que o gerador fez: apague a pasta $dxPort (veja antes se há uns 36 GB livres no drive) e"
                } else { $como += '. Confira essa pasta e' }
                $como += ' escolha de novo o arquivo do jogo, sem apagá-lo antes de a geração terminar)'
            } else {
                $como = " (o PS3_GAME de lá é um atalho que não leva ao jogo: $(Descrever-Atalhos (Join-Path $d 'PS3_GAME')))"
            }
        }
        # report 33: a pasta escolhida era a dos ports do launcher (a que tem gow-ascension\ dentro), não a do jogo
        $cheio = [IO.Path]::GetFullPath($d).TrimEnd('\')
        $raizPort = [IO.Path]::GetFullPath($R).TrimEnd('\')
        # reports 1549/1551/1552 (30/11): a raiz do drive onde o port está (D:\ com D:\gow-ascension) virava "a pasta
        # do CÓDIGO do port" (o gerar.ps1 e o NOVIDADES.md do próprio port instalado, um nível abaixo), e a comparação
        # com a pasta de cima do port não valia para uma raiz ("D:" contra "D:\")
        $paiPort = (Split-Path $raizPort).TrimEnd('\')
        $raizDrive = $cheio -match '^[A-Za-z]:$'
        if ($cheio -ieq $raizPort -or $cheio -ieq $paiPort -or ($raizDrive -and -not $como)) {
            $onde = if ($raizDrive) { "essa é a raiz do drive $cheio\" } else { 'essa é a pasta onde o launcher instala os ports' }
            if ($raizDrive -and $cheio -ieq $paiPort) { $onde += ', onde o launcher instalou o port' }
            $como = (" ($onde, não a pasta do jogo, e o jogo não está nela nem até três pastas abaixo; dentro dela há: " +
                     "$(Listar-Pasta $d). Escolha exatamente a pasta do jogo, a que tem PS3_GAME, ou o arquivo dele)")
        }
        # reports 99 e 101: a pasta escolhida é o código do port (o gow-ascension-pc baixado do GitHub), não o jogo
        elseif (@(Get-ChildItem -LiteralPath $d -Recurse -Depth 1 -Force -ErrorAction SilentlyContinue |
                  Where-Object { -not $_.FullName.StartsWith($raizPort + '\', [StringComparison]::OrdinalIgnoreCase) -and
                                 $_.Name -in @('gerar.ps1', 'ps3recomp', 'NOVIDADES.md') }).Count -ge 2 -or
                (Split-Path -Leaf $cheio) -ieq 'ps3recomp') {
            $como = (' (essa é a pasta do CÓDIGO do port, o gow-ascension-pc baixado do GitHub, não o jogo: o launcher ' +
                     'já baixa o port sozinho. Escolha aqui a sua cópia do God of War: Ascension do PS3, a pasta com ' +
                     'PS3_GAME ou o arquivo baixado dela)')
        }
        # report 394: a pasta escolhida é a do update/DLC no RPCS3 (dev_hdd0\game\BCUS98232), não o disco: o disco
        # está na lista do RPCS3 (games.yml) ou nas pastas dele (games, dev_hdd0\disc)
        elseif ($cheio -match '^(.+?)\\dev_hdd0\\game(\\|$)') {
            $vizinho = Achar-PS3Game $Matches[1]
            if ($vizinho) {
                Msg "a pasta escolhida é a do update/DLC no RPCS3 (dev_hdd0\game), não o disco; usando o disco em $vizinho"
                return $vizinho
            }
            $como = (' (essa é a pasta do update/DLC no RPCS3, dev_hdd0\game, não o disco: o disco é o que você abre no ' +
                     'RPCS3 para jogar, a pasta com PS3_GAME ou o arquivo .iso/.7z/.zip/.rar dele)')
        }
        # reports 129 e 130: a pasta escolhida é a do update (o .pkg do 1.12), não a do disco; o disco costuma estar
        # ao lado, na pasta de cima
        elseif (@(Get-ChildItem -LiteralPath $d -Filter *.pkg -File -ErrorAction SilentlyContinue).Count -gt 0) {
            $pai = Split-Path $cheio
            $vizinho = if ($pai) { Achar-PS3Game $pai } else { $null }
            if ($vizinho) {
                Msg "a pasta escolhida tem o update do jogo (.pkg), não o disco; usando o disco em $vizinho"
                return $vizinho
            }
            $como = (' (essa pasta tem um update do jogo, o .pkg, não o disco: o update 1.04 o gerador baixa sozinho. ' +
                     'Escolha a pasta do disco, a que tem PS3_GAME, ou o arquivo .iso/.7z/.zip/.rar dele)')
        }
        # um .rar dividido em partes (.part1.rar, .r00, .001) que não deu para usar sozinho
        elseif ($rarPartes) {
            $como = (" (lá dentro há um arquivo dividido em partes, $($rarPartes[0].Name): extraia-o com o 7-Zip ou o WinRAR " +
                     'numa pasta e escolha essa pasta, a que fica com PS3_GAME)')
        }
        $npid = Versao-Digital $d
        if ($npid) { throw (Texto-Digital $npid) }
        # o que há lá dentro (e um nível abaixo), para quem escolheu uma pasta com nome de .iso ou a pasta errada
        if (-not $como) { $como = " (dentro dela há: $(Listar-Pasta $d))" }
        throw ("não achei o jogo (PS3_GAME com USRDIR) em $d$como. No launcher, clique em `"Escolher o disco de novo`" e " +
               'escolha o arquivo do jogo (.7z, .zip, .rar ou .iso) ou a pasta onde ele foi extraído.')
    }
    return $achou
}
# o jogo já preparado (etapa 2 feita) e o disco informado: se a junção para o PS3_GAME não leva mais ao disco, só ela
# é refeita, sem refazer etapa nenhuma. Quem moveu ou apagou a pasta do disco, ou o tinha num HD agora desligado,
# escolhe o disco de novo no launcher e o jogo volta a achá-lo em segundos (sem ele, o jogo abria e fechava sem dizer
# nada). Uma junção que ainda leva a um disco fica como está, e o teste é o mesmo do Achar-PS3Game (PS3_GAME\USRDIR):
# a 1ª versão exigia o PARAM.SFO e parou o "gerar de novo" de um jogador. rmdir numa junção, mesmo quebrada, apaga só
# a junção; numa pasta de verdade com arquivos, não apaga nada.
#
# A junção aponta sempre para a pasta REAL (Destino-Real segue atalhos e junções até ela) e a atual só é desfeita
# depois de o destino novo estar conferido: no PC de um jogador, o PS3_GAME da pasta do disco era ele mesmo um atalho
# para vfs\PS3_GAME, e refazer a junção para lá fechou um círculo (vfs -> disco -> vfs) e perdeu o caminho do jogo.
function Destino-Real([string]$p) {
    $vistos = @{}
    for ($i = 0; $i -lt 16; $i++) {
        $chave = [IO.Path]::GetFullPath($p).TrimEnd('\').ToLowerInvariant()
        if ($vistos[$chave]) { return $null }   # um círculo de atalhos
        $vistos[$chave] = 1
        $it = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if (-not $it) { return $null }
        if (-not $it.LinkType) { return $it.FullName }
        $t = @($it.Target)[0]
        if (-not $t) { return $null }
        if (-not [IO.Path]::IsPathRooted($t)) { $t = Join-Path (Split-Path $p) $t }
        $p = $t
    }
    return $null
}
function Descrever-Atalhos([string]$p) {
    $partes = @()
    for ($i = 0; $i -lt 6; $i++) {
        $it = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if (-not $it) { $partes += "$p (não existe)"; break }
        if (-not $it.LinkType) { $partes += "$p (pasta)"; break }
        $t = @($it.Target)[0]
        $partes += "$p ($($it.LinkType) para $t)"
        $p = $t
    }
    return ($partes -join ' -> ')
}
# Sem junção: o vfs\PS3_GAME vira um espelho do disco, com as pastas de verdade e cada arquivo ligado ao do disco por
# link físico (o mesmo arquivo com dois nomes: nada é copiado nem ocupa espaço a mais, mas só no mesmo drive). A marca
# diz que a pasta é um espelho do gerador: só uma pasta com ela é apagada (rmdir /s apaga os nomes do espelho; os
# arquivos do disco ficam). Uma pasta de verdade sem a marca pode ser a única cópia do jogador e nunca é apagada.
$MARCA_ESPELHO = '.otavix-espelho'
# Reports 747/748: o Add-Type falhou com "O cliente não tem o privilégio necessário" (projeto num drive externo). Sem a
# classe, o espelho de links físicos não existe neste PC e a ligação do disco segue para o modo direto (Espelhar-Disco).
if (-not ('LinkFisico' -as [type])) { try { Add-Type -ErrorAction Stop @"
using System; using System.Runtime.InteropServices;
public static class LinkFisico {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  public static extern bool CreateHardLink(string novo, string existente, IntPtr reservado);
}
"@ } catch { Msg "links físicos indisponíveis neste PC ($($_.Exception.Message.Trim()))" } }
# Report 340 (29/10): o disco em outro drive, sem junção (falta de privilégio), sem link físico (não atravessa
# drives) e sem espaço para a cópia de 34 GB. O jogo então lê o disco direto de onde ele está: vfs\disco_direto.txt
# guarda a pasta que contém o PS3_GAME (o boot do gowa.exe aponta o /dev_bdvd para lá; o update continua no vfs), e o
# vfs\PS3_GAME vira uma pasta mínima com a marca do gerador, o PARAM.SFO e os ícones (o launcher confere o PARAM.SFO).
function Arquivo-Direto { Join-Path (Join-Path $R 'vfs') 'disco_direto.txt' }
function Disco-Direto {
    $f = Arquivo-Direto
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    $raiz = ([IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)).Trim()
    # report 1016 (09/11): o disco direto de uma instalação antiga estava em G:, que não existe mais; o Join-Path do
    # PowerShell estoura com unidade inexistente. [IO.Path]::Combine não olha a unidade: o Test-Path diz que não há
    # disco ali e a geração segue com o disco escolhido agora.
    try { $p = [IO.Path]::Combine($raiz, 'PS3_GAME') } catch { return $null }
    if (Test-Path -LiteralPath ([IO.Path]::Combine($p, 'USRDIR')) -PathType Container) { return $p }
    return $null
}
# a pasta do disco que o jogo lê: a direta, se houver, senão o vfs\PS3_GAME (junção, espelho ou cópia)
function Pasta-Do-Disco([string]$pg) { $d = Disco-Direto; if ($d) { $d } else { $pg } }
function Ligar-Direto([string]$real, [string]$pg) {
    New-Item -ItemType Directory -Force $pg | Out-Null
    [IO.File]::WriteAllText((Join-Path $pg $MARCA_ESPELHO), "direto para $real`r`n")
    foreach ($a in 'PARAM.SFO', 'ICON0.PNG', 'PIC1.PNG') {
        $o = Join-Path $real $a
        if (Test-Path -LiteralPath $o) { Copy-Item -LiteralPath $o -Destination (Join-Path $pg $a) -Force }
    }
    [IO.File]::WriteAllText((Arquivo-Direto), (Split-Path -Parent $real), (New-Object Text.UTF8Encoding($false)))
    Msg "o disco fica onde está ($real): o jogo lê direto de lá, sem copiar (não mova nem desligue esse drive)"
}
function Tirar-Ligacao([string]$pg) {
    $it = Get-Item -LiteralPath $pg -Force -ErrorAction SilentlyContinue
    if (-not $it) { return }
    if ($it.LinkType) { SemExcecao { cmd /c "rmdir `"$pg`" 2>&1" } | Out-Null; return }   # só a junção
    if (Test-Path -LiteralPath (Join-Path $pg $MARCA_ESPELHO)) { SemExcecao { cmd /c "rmdir /s /q `"$pg`" 2>&1" } | Out-Null; return }
    # report 1054 (10/11): uma PASTA de verdade de uma geração antiga no lugar da ligação; o mklink /J falhava as três
    # vezes ("a junção do disco não abriu") e o plano B parava pedindo para apagá-la. Vazia, sai; com conteúdo (pode
    # ser uma cópia posta ali à mão), é renomeada, nunca apagada, e a ligação nova segue.
    if (-not @(Get-ChildItem -LiteralPath $pg -Force -ErrorAction SilentlyContinue).Count) {
        Remove-Item -LiteralPath $pg -Force -ErrorAction SilentlyContinue
        return
    }
    $novo = "$pg.antigo-$(Get-Date -Format yyyyMMdd-HHmmss)"
    try {
        Rename-Item -LiteralPath $pg -NewName (Split-Path -Leaf $novo) -ErrorAction Stop
        Msg "$pg era uma pasta de verdade de uma geração antiga: renomeada para $novo (nada foi apagado)"
    } catch { Msg "$pg é uma pasta de verdade e não deu para renomeá-la: $($_.Exception.Message)" }
}
function Espelhar-Disco([string]$de, [string]$para) {
    if (-not ('LinkFisico' -as [type])) { throw 'links físicos indisponíveis neste PC' }
    New-Item -ItemType Directory -Force $para | Out-Null
    [IO.File]::WriteAllText((Join-Path $para $MARCA_ESPELHO), "links físicos para $de`r`n")
    $n = 0
    $pastas = New-Object System.Collections.Generic.Stack[string]
    $pastas.Push($de)
    while ($pastas.Count) {
        $d = $pastas.Pop()
        $alvo = $para + $d.Substring($de.Length)
        [IO.Directory]::CreateDirectory($alvo) | Out-Null
        foreach ($f in [IO.Directory]::GetFiles($d)) {
            if (-not [LinkFisico]::CreateHardLink((Join-Path $alvo ([IO.Path]::GetFileName($f))), $f, [IntPtr]::Zero)) {
                $cod = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
                throw ("$f (erro {0}: {1})" -f $cod, (New-Object ComponentModel.Win32Exception $cod).Message)
            }
            $n++
        }
        foreach ($s in [IO.Directory]::GetDirectories($d)) {
            # uma junção dentro do disco não se atravessa num PC destes: sem ela faltariam arquivos ao jogo
            if ([IO.File]::GetAttributes($s) -band [IO.FileAttributes]::ReparsePoint) { throw "$s é um atalho dentro do disco" }
            $pastas.Push($s)
        }
    }
    return $n
}
# a ligação de $pg ao PS3_GAME do disco ($real), conferida pelo USRDIR. Primeiro a junção: às vezes o Windows deixa
# uma recém-criada que não se atravessa (o destino certo no fsutil, mas nada aparece por ela), e criá-la de novo
# resolve; a espera também cobre um antivírus que segure a junção nova. Num PC onde nenhuma junção abre (um jogador
# com o Windows 11 25H2, 26200: "Junção criada" três vezes e nada dentro dela, para uma pasta de verdade em Downloads),
# o espelho de links físicos. GOWA_TESTE_SEM_JUNCAO=1 (testes) pula a junção, como num PC desses.
function Ligar-Disco([string]$pg, [string]$real) {
    if ([IO.Path]::GetFullPath($real).TrimEnd('\') -ieq [IO.Path]::GetFullPath($pg).TrimEnd('\')) {
        if (Test-Path -LiteralPath (Join-Path $pg 'USRDIR') -PathType Container) { return }
        throw "o disco escolhido é a própria pasta do jogo ($pg). Escolha o arquivo do jogo (.7z, .zip, .rar ou .iso) ou a pasta onde ele foi extraído."
    }
    $saida = @()
    Remove-Item -LiteralPath (Arquivo-Direto) -Force -ErrorAction SilentlyContinue   # o modo direto se refaz se precisar
    $semJuncao = $env:GOWA_TESTE_SEM_JUNCAO -eq '1'
    for ($tentativa = 1; $tentativa -le 3 -and -not $semJuncao; $tentativa++) {
        Tirar-Ligacao $pg
        $saida += SemExcecao { cmd /c "mklink /J `"$pg`" `"$real`" 2>&1" }
        for ($i = 0; $i -lt 10; $i++) {
            if (Test-Path -LiteralPath (Join-Path $pg 'USRDIR') -PathType Container) { return }
            Start-Sleep -Milliseconds 300
        }
        Msg "a junção do disco não abriu (tentativa $tentativa de 3)"
    }
    if (-not $semJuncao) {
        # report 44 (Windows 11 26200 de novo, disco em D: e 18 GB a menos do que a cópia pede): o drive do disco vai
        # para o log, e um link simbólico, que o Windows resolve por outro caminho que a junção, é tentado antes dos
        # links físicos. Ele só se cria com o modo de desenvolvedor ligado ou como administrador; senão segue adiante.
        try { $di = [IO.DriveInfo]([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($real))); Msg "drive do disco: $($di.Name) $($di.DriveType) $($di.DriveFormat)" } catch {}
        Tirar-Ligacao $pg
        $saida += SemExcecao { cmd /c "mklink /D `"$pg`" `"$real`" 2>&1" }
        for ($i = 0; $i -lt 10; $i++) {
            if (Test-Path -LiteralPath (Join-Path $pg 'USRDIR') -PathType Container) { Msg 'disco ligado por link simbólico'; return }
            Start-Sleep -Milliseconds 300
        }
    }
    Msg 'a junção não abre neste PC: ligando os arquivos do disco um a um, por link físico (nada é copiado)'
    Tirar-Ligacao $pg
    if (Test-Path -LiteralPath $pg) {
        throw "não deu para ligar o disco: $pg já existe e não é uma junção nem um espelho do gerador ($(Descrever-Atalhos $pg)). Apague essa pasta e gere de novo."
    }
    try { $n = Espelhar-Disco $real $pg }
    catch {
        $erro = $_.Exception.Message
        Tirar-Ligacao $pg
        # o disco em outro drive (erro 17): o link físico não atravessa drives. Report 27: o disco em J: (pelo jeito
        # um drive de rede ou virtual, onde a junção também não abre) e o port em C:. Copia o disco para o port.
        # Report 32: em H:, o link físico deu "erro 5: Acesso negado"; com o disco em outro drive, qualquer falha leva
        # à cópia (lá o link físico nunca daria certo).
        # Report 123: no mesmo drive, mas dentro do OneDrive (arquivos que podem estar só na nuvem), o link físico deu
        # "privilégios insuficientes": qualquer falha do link leva à cópia.
        # Report 340: em vez de copiar 34 GB, o jogo lê o disco de onde ele está (Ligar-Direto); a cópia fica de reserva
        try {
            Ligar-Direto $real $pg
            if (Disco-Direto) { return }
            throw 'o modo direto não ficou de pé'
        } catch {
            $erro = "$erro; o modo direto falhou: $($_.Exception.Message)"
            Tirar-Ligacao $pg
            Remove-Item -LiteralPath (Arquivo-Direto) -Force -ErrorAction SilentlyContinue
        }
        try {
            Copiar-Disco $real $pg
            if (Test-Path -LiteralPath (Join-Path $pg 'USRDIR') -PathType Container) { Msg "disco copiado de $real"; return }
            throw 'a cópia ficou sem o USRDIR'
        } catch {
            $erro = "$erro; a cópia também falhou: $($_.Exception.Message)"
            Tirar-Ligacao $pg
        }
        throw ("não deu para ligar o disco em $pg ($real): a junção não abre neste PC ($(($saida | Out-String).Trim())) " +
               "e o link físico falhou: $erro. Mova a pasta do jogo para o mesmo drive do port " +
               "($(Split-Path -Qualifier $pg)) e escolha o disco de novo no launcher.")
    }
    if (-not (Test-Path -LiteralPath (Join-Path $pg 'USRDIR') -PathType Container)) {
        throw "não deu para ligar o disco em $pg ($real): o espelho de links físicos ficou sem o USRDIR."
    }
    Msg "disco ligado por links físicos: $n arquivos de $real"
}
# Sem junção e em outro drive: uma cópia do PS3_GAME na pasta do port (~34 GB), conferido o espaço livre antes
# (o tamanho do disco mais 2 GB). A marca é a mesma do espelho: ao escolher outro disco, a cópia é apagada e refeita
# do disco escolhido, que existe (o Ligar-Disco o confere antes). robocopy: códigos de 0 a 7 são sucesso.
function Copiar-Disco([string]$de, [string]$para) {
    $tam = (Get-ChildItem -LiteralPath $de -Recurse -File -Force | Measure-Object -Property Length -Sum).Sum
    $drive = Split-Path -Qualifier $para
    $livre = (Get-PSDrive -Name $drive.TrimEnd(':')).Free
    if ($livre -lt $tam + 2GB) {
        throw ("faltam {0:N1} GB livres em {1} para copiar o disco ({2:N1} GB)" -f (($tam + 2GB - $livre) / 1GB), $drive, ($tam / 1GB))
    }
    Msg ("sem atalho possível para o drive {0}, copiando o disco ({1:N1} GB) para a pasta do port (leva alguns minutos)" -f (Split-Path -Qualifier $de), ($tam / 1GB))
    New-Item -ItemType Directory -Force $para | Out-Null
    [IO.File]::WriteAllText((Join-Path $para $MARCA_ESPELHO), "cópia de $de`r`n")
    $saida = SemExcecao { robocopy $de $para /E /R:1 /W:1 /NP /NFL /NDL /NJH /NJS 2>&1 }
    if ($LASTEXITCODE -ge 8) { throw "o robocopy falhou (código $LASTEXITCODE): $(($saida | Out-String).Trim())" }
}
# Os campos de texto (fmt 0x204) de um PARAM.SFO; vazio se o arquivo não for um SFO.
function Ler-Sfo([string]$arq) {
    $r = @{}
    try {
        $b = [IO.File]::ReadAllBytes($arq)
        if ($b.Length -lt 20 -or [Text.Encoding]::ASCII.GetString($b, 1, 3) -ne 'PSF') { return $r }
        $kt = [BitConverter]::ToUInt32($b, 8); $dt = [BitConverter]::ToUInt32($b, 12); $n = [BitConverter]::ToUInt32($b, 16)
        for ($e = 0; $e -lt $n; $e++) {
            $p = 20 + 16 * $e
            $ko = $kt + [BitConverter]::ToUInt16($b, $p); $fmt = [BitConverter]::ToUInt16($b, $p + 2)
            $ln = [BitConverter]::ToUInt32($b, $p + 4); $do = $dt + [BitConverter]::ToUInt32($b, $p + 12)
            $fim = [Array]::IndexOf($b, [byte]0, [int]$ko)
            if ($fmt -eq 0x204 -and $fim -gt $ko) {
                $r[[Text.Encoding]::ASCII.GetString($b, $ko, $fim - $ko)] = [Text.Encoding]::UTF8.GetString($b, $do, $ln).TrimEnd([char]0)
            }
        }
    } catch { }
    $r
}
# Por que a pasta não é o update 1.04 do BCUS98232 (vazio se for): o PARAM.SFO dela diz o jogo (TITLE_ID), se é update
# (CATEGORY GD; o disco é DG) e a versão (APP_VER).
function Motivo-Update([string]$pasta) {
    $sfo = Join-Path $pasta 'PARAM.SFO'
    if (-not (Test-Path -LiteralPath $sfo -PathType Leaf)) {
        if (Test-Path -LiteralPath (Join-Path $pasta 'PS3_GAME') -PathType Container) { return 'é a pasta do disco, não a do update' }
        return 'a pasta não tem o update (PARAM.SFO e USRDIR\GOWA.SELF)'
    }
    $s = Ler-Sfo $sfo
    if ($s['TITLE_ID'] -ne $script:TITULO) { return "é de outra versão ou de outro jogo ($($s['TITLE_ID'])); o disco é o $($script:TITULO)" }
    if ($s['CATEGORY'] -ne 'GD') { return 'é o disco, não o update' }
    if ($s['APP_VER'] -ne '01.04') { return "é a versão $($s['APP_VER']); o port precisa da 01.04" }
    if (-not (Test-Path -LiteralPath (Join-Path $pasta 'USRDIR\GOWA.SELF') -PathType Leaf)) { return 'falta o USRDIR\GOWA.SELF' }
    ''
}
# O update escolhido no launcher (26/10, report 30: um jogador escolheu ali a mesma pasta do disco e a geração parou).
# Serve o .pkg, a pasta do update instalado e as pastas em volta onde o RPCS3 o guarda (dev_hdd0\game\BCUS98232), ou
# um arquivo de dentro dela. Devolve @{ caminho } com o .pkg ou a pasta, ou @{ motivo } quando nenhuma serve.
function Achar-Update([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        if ($p -match '\.pkg$') { return @{ caminho = $p } }
        $p = Split-Path -Parent $p
    }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { return @{ motivo = 'não existe mais' } }
    $motivo = ''
    $t = $script:TITULO
    foreach ($c in @($p, (Join-Path $p $t), (Join-Path $p "game\$t"), (Join-Path $p "dev_hdd0\game\$t"),
                     (Split-Path -Parent $p))) {
        if (-not $c -or -not (Test-Path -LiteralPath $c -PathType Container)) { continue }
        $m = Motivo-Update $c
        if (-not $m) { return @{ caminho = $c } }
        if (-not $motivo) { $motivo = $m }
    }
    # um .pkg do jogo solto na pasta, o do 1.04 antes (a versão é conferida depois de extraído)
    $pkg = Get-ChildItem -LiteralPath $p -Filter '*.pkg' -File -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match $script:TITULO } | Sort-Object { $_.Name -notmatch '0104|1\.04' } | Select-Object -First 1
    if ($pkg) { return @{ caminho = $pkg.FullName } }
    @{ motivo = $motivo }
}
# O TITLE_ID do PARAM.SFO de um PS3_GAME ('' sem PARAM.SFO legível).
function Id-Disco([string]$ps3game) {
    $sfo = Join-Path $ps3game 'PARAM.SFO'
    if (-not (Test-Path -LiteralPath $sfo -PathType Leaf)) { return '' }
    [string](Ler-Sfo $sfo)['TITLE_ID']
}
# O disco tem que ser o americano (26/10, report 31: o europeu, BCES01741, gerou o jogo, porque o update 1.04 vem à
# parte, e o jogo lia os arquivos dele, esperava e fechava sem dizer nada). Sem PARAM.SFO legível, segue: uma cópia
# incompleta ainda serve (o jogo tira o título do update).
function Conferir-Regiao([string]$ps3game) {
    $id = Id-Disco $ps3game
    if (-not $id) { return }
    if ($VERSOES.Contains($id)) {
        Usar-Versao $id
        if ($id -ne 'BCUS98232') { Msg "disco: versão $($VERSOES[$id].nome) ($id); o update 1.04 e a conferência dos arquivos são os dela" }
        return
    }
    if ($id -match '^NP') { throw (Texto-Digital $id) }
    $reg = switch -regex ($id) { '^B[CL]ES' { 'europeia' } '^B[CL]AS' { 'asiática' } '^B[CL]J[SM]' { 'japonesa' } default { 'de outra região' } }
    throw ("este disco é a versão $reg do God of War: Ascension ($id). O port funciona com a versão americana " +
           '(BCUS98232) e com as europeias (BCES01741 e BCES01742): os arquivos das outras versões são diferentes ' +
           'e o jogo fecha ao abrir. No launcher, clique em "Escolher o disco de novo" e escolha uma cópia de uma dessas versões.')
}
# Reports 62 e 64 (27/10): o jogo abria e fechava sozinho, sem erro. Faltava um arquivo do disco na cópia do jogador
# (EXTRASCIN2.PSARC num, GAME.PSARC no outro: extração ou cópia interrompida), e o jogo sai quando não acha um deles.
# A lista dados\disco_bcus98232.tsv tem o nome e o tamanho de cada arquivo que o jogo lê do disco americano (só isso,
# nada do jogo); o que faltar ou vier com outro tamanho para a geração com a lista.
function Conferir-Arquivos([string]$pg) {
    # 18/11: numa cópia europeia extraída de um .7z, ARCHIVES e LOCALIZED_ARCHIVES vieram com um ponto no fim do nome
    # ("ARCHIVES."), que o Windows não abre pelo caminho normal: o jogo não acharia a lista de pacotes. Volta ao nome certo.
    foreach ($n in @('ARCHIVES', 'LOCALIZED_ARCHIVES')) {
        $certo = Join-Path $pg "USRDIR\$n"
        $comPonto = '\\?\' + [IO.Path]::GetFullPath($certo) + '.'
        try {
            if (-not (Test-Path -LiteralPath $certo) -and [IO.File]::Exists($comPonto)) {
                [IO.File]::Move($comPonto, ('\\?\' + [IO.Path]::GetFullPath($certo)))
                Msg "$n estava com um ponto no fim do nome (""$n.""): renomeado"
            }
        } catch { Msg "não deu para renomear ""$n."" ($($_.Exception.Message))" }
    }
    if (-not $VERSOES[$script:TITULO].lista) { return }
    $lista = Join-Path $R $VERSOES[$script:TITULO].lista
    if (-not (Test-Path -LiteralPath $lista)) { return }
    $ruins = @(); $psarcRuins = @()
    foreach ($linha in [IO.File]::ReadAllLines($lista)) {
        $nome, $tam = $linha -split "`t"
        if (-not $nome) { continue }
        # Report 1677 (22/12): o TPPS.PSARC do disco é um pacote vazio de 121 bytes; o jogo abre o do update 1.04, que o
        # gerador sempre instala. Ruim ou ausente na cópia, ele não faz falta.
        if ($nome -eq 'USRDIR/TPPS.PSARC') { continue }
        $alvo = Join-Path $pg ($nome -replace '/', '\')
        $f = Get-Item -LiteralPath $alvo -Force -ErrorAction SilentlyContinue
        # Reports 161, 162, 163, 166, 174 e 177 (28/10): cópia tirada do PS3 para um pendrive FAT32 (sem arquivos de
        # mais de 4 GB) vem com o EXTRASCIN2.PSARC (9,3 GB) em partes .66600, .66601, ...: junta as partes uma vez.
        if (-not $f -and (Test-Path -LiteralPath "$alvo.66600")) {
            Msg "juntando as partes de $nome (cópia de pendrive FAT32: .66600, .66601, ...)"
            $saida = [IO.File]::Create("$alvo.juntando")
            try {
                for ($k = 0; (Test-Path -LiteralPath ("{0}.666{1:D2}" -f $alvo, $k)); $k++) {
                    $parte = [IO.File]::OpenRead(("{0}.666{1:D2}" -f $alvo, $k))
                    try { $parte.CopyTo($saida, 4MB) } finally { $parte.Dispose() }
                }
            } finally { $saida.Dispose() }
            if ((Get-Item -LiteralPath "$alvo.juntando").Length -eq [int64]$tam) {
                Move-Item -LiteralPath "$alvo.juntando" -Destination $alvo
                Msg "$nome montado das partes"
            } else { Remove-Item -LiteralPath "$alvo.juntando" -Force }
            $f = Get-Item -LiteralPath $alvo -Force -ErrorAction SilentlyContinue
        }
        if (-not $f) { $ruins += "$nome (falta)" }
        elseif ($f.Length -eq [int64]$tam -and $nome -like '*.PSARC' -and $nome -notmatch '/(GAME|SHELL)\.PSARC$') {
            # report 1677: o jogo confere os 4 primeiros bytes de todo .PSARC ao abrir (código 5); a geração só olhava os
            # do GAME e do SHELL (cópia criptografada, mais abaixo) e o jogador só descobria depois de gerar tudo
            $cab = New-Object byte[] 4; $lidos = 0
            try { $fs = [IO.File]::OpenRead($alvo); try { $lidos = $fs.Read($cab, 0, 4) } finally { $fs.Dispose() } } catch { continue }
            if ($lidos -eq 4 -and [Text.Encoding]::ASCII.GetString($cab) -ne 'PSAR') { $psarcRuins += "$nome (conteúdo errado)" }
        }
        elseif ($f.Length -ne [int64]$tam) { $ruins += ("{0} ({1}, devia ter {2})" -f $nome, (Tamanho $f.Length), (Tamanho ([int64]$tam))) }
    }
    # Reports 1026-1029, 1033, 1036, 1037, 1043, 1045 (09/11): vários jogadores com a MESMA cópia, GAME.PSARC com
    # 4.801.906 bytes e sem os pacotes de idiomas, do multiplayer e dos extras: uma versão reduzida que circula, não uma
    # cópia interrompida. Copiar de novo não resolve; a mensagem diz isso.
    $gp = Get-Item -LiteralPath (Join-Path $pg 'USRDIR\GAME.PSARC') -Force -ErrorAction SilentlyContinue
    if ($ruins -and $gp -and $gp.Length -eq 4801906) {
        throw ("a sua cópia do jogo é uma versão reduzida (sem os idiomas, o multiplayer e os extras, e com o " +
               "GAME.PSARC modificado), e o port precisa do disco completo: $($ruins.Count) arquivo(s) faltando ou " +
               "diferentes. Copiar de novo a mesma versão não resolve: use uma cópia completa do disco (americano " +
               'BCUS98232 ou europeu BCES01741) e, no launcher, clique em "Escolher o disco de novo".')
    }
    if ($ruins) {
        throw ("a sua cópia do jogo está incompleta: $($ruins.Count) arquivo(s) do disco faltando ou cortados: " +
               (($ruins | Select-Object -First 6) -join '; ') + $(if ($ruins.Count -gt 6) { '; ...' }) + ". " +
               "Sem eles o jogo abre e fecha sozinho. Extraia ou copie o jogo de novo (confira o espaço livre e se o " +
               'antivírus não apagou nada) e, no launcher, clique em "Escolher o disco de novo".')
    }
    # Reports 153, 155 e 157 (27/10): o jogo abria e fechava sem desenhar nada, com todos os arquivos no tamanho certo.
    # Era uma .iso criptografada (as da Redump): os nomes e tamanhos se leem, mas o conteúdo vem cifrado, e o jogo sai
    # ao ler a lista de pacotes. USRDIR\ARCHIVES é essa lista, em texto ("19", "GAME.PSARC", ...) em todo disco americano.
    $arq = Join-Path $pg 'USRDIR\ARCHIVES'
    if (Test-Path -LiteralPath $arq) {
        $b = [IO.File]::ReadAllBytes($arq)
        $txt = [Text.Encoding]::ASCII.GetString($b)
        if ($b.Length -lt 2 -or $b[0] -lt 0x30 -or $b[0] -gt 0x39 -or $txt -notmatch 'GAME\.PSARC') {
            throw ('a sua cópia do jogo está criptografada: os arquivos estão lá, mas o conteúdo vem cifrado (é o caso ' +
                   'das .iso da Redump, feitas para gravar em disco), e com ele o jogo abre e fecha sozinho. O port precisa ' +
                   'de uma cópia decriptada: a pasta com PS3_GAME tirada do seu PS3 ou do RPCS3, ou uma .iso decriptada. ' +
                   'No launcher, clique em "Escolher o disco de novo" e escolha essa cópia.')
        }
    }
    # Report 1365 (19/11): numa cópia criptografada o ARCHIVES saiu legível e passou acima, mas todos os .PSARC vinham
    # cifrados: o jogo abria, a conferência dele recusava e ele fechava (código 5). Todo .PSARC começa com "PSAR";
    # olhamos os 4 primeiros bytes do GAME.PSARC e do SHELL.PSARC (os dois que o jogo lê primeiro).
    foreach ($nome in @('GAME.PSARC', 'SHELL.PSARC')) {
        $f = Join-Path $pg "USRDIR\$nome"
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { continue }
        $cab = New-Object byte[] 4; $lidos = 0
        try { $fs = [IO.File]::OpenRead($f); try { $lidos = $fs.Read($cab, 0, 4) } finally { $fs.Dispose() } } catch { continue }
        if ($lidos -eq 4 -and [Text.Encoding]::ASCII.GetString($cab) -ne 'PSAR') {
            throw ('a sua cópia do jogo está criptografada: os arquivos estão lá, mas o conteúdo vem cifrado (é o caso ' +
                   'das .iso da Redump, feitas para gravar em disco; o ' + $nome + ' não começa como um pacote do jogo), e ' +
                   'com ela o jogo abre e fecha sozinho. O port precisa de uma cópia decriptada: a pasta com PS3_GAME ' +
                   'tirada do seu PS3 ou do RPCS3, ou uma .iso decriptada. No launcher, clique em "Escolher o disco de ' +
                   'novo" e escolha essa cópia.')
        }
    }
    if ($psarcRuins) {
        throw ("a sua cópia do jogo tem $($psarcRuins.Count) arquivo(s) com o conteúdo errado: " +
               (($psarcRuins | Select-Object -First 6) -join '; ') + $(if ($psarcRuins.Count -gt 6) { '; ...' }) + ". " +
               "Com eles o jogo abre e fecha sozinho. Extraia ou copie o jogo de novo e, no launcher, clique em " +
               '"Escolher o disco de novo".')
    }
}
function Extrair-Pkg([string]$pkg) {
    $tmp = Join-Path $R 'out\update_pkg'
    Exec $LOG "$ENGINE_BIN\pkg.exe `"$pkg`" `"$tmp`""
    $sfo = Get-ChildItem $tmp -Recurse -Filter PARAM.SFO | Select-Object -First 1
    if (-not $sfo) {
        # report 1438: o .pkg conferido pelo SHA-1 e o pkg.exe saiu sem erro e sem extrair nada
        if (-not (Test-Path -LiteralPath $tmp) -or -not (Get-ChildItem -LiteralPath $tmp -Recurse -File | Select-Object -First 1)) {
            Falha-Sem-Saida "pkg.exe -> $tmp"
        }
        throw "o PKG não trouxe PARAM.SFO ($tmp)"
    }
    $sfo.DirectoryName
}
if ($Disco -and (Test-Path (Join-Path $OUT '2_jogo.ok'))) {
    $pg = Join-Path (Join-Path $R 'vfs') 'PS3_GAME'
    # refeita também quando o disco ligado é de outra região (ver Conferir-Regiao): o jogador escolhe o americano
    # depois, e a ligação que abria levava ainda ao outro
    $pgReal = Pasta-Do-Disco $pg   # o modo direto (report 340): o disco fica no outro drive
    $quebrado = -not (Test-Path -LiteralPath (Join-Path $pgReal 'USRDIR') -PathType Container)
    $idLigado = if ($quebrado) { '' } else { Id-Disco $pgReal }
    if ($idLigado -and $VERSOES.Contains($idLigado)) { Usar-Versao $idLigado }
    # reports 379 e 389 (29/10): com o jogo gerado, "Escolher o disco de novo" também religa quando a cópia ligada
    # tem arquivo faltando ou cortado, ou quando a pasta escolhida é outra (só com junção ou modo direto: o espelho
    # de links físicos e a cópia ficam, salvo arquivo ruim). Um arquivo compactado não entra na comparação (seria
    # extraído de novo); ele religa só nos casos de antes.
    $ruim = $false; $outro = $false
    if (-not $quebrado) {
        try { Conferir-Arquivos $pgReal } catch { $ruim = $true; Msg "a cópia do disco ligada tem problema ($($_.Exception.Message)); ligando o disco escolhido" }
    }
    $itPg = Get-Item -LiteralPath $pg -Force -ErrorAction SilentlyContinue
    if (-not $quebrado -and -not $ruim -and (($itPg -and $itPg.LinkType) -or (Disco-Direto)) -and
        (Test-Path -LiteralPath $Disco -PathType Container)) {
        $f = Achar-PS3Game $Disco
        $atual = Destino-Real $pgReal
        $esc = if ($f) { Destino-Real (Join-Path $f 'PS3_GAME') } else { $null }
        if ($esc -and $atual -and [IO.Path]::GetFullPath($esc).TrimEnd('\') -ine [IO.Path]::GetFullPath($atual).TrimEnd('\')) {
            $outro = $true
            Msg "disco escolhido em outra pasta ($esc; o ligado era $atual)"
        }
    }
    if ($quebrado -or $ruim -or $outro -or ($idLigado -and -not $VERSOES.Contains($idLigado))) {
        $Disco = Achar-Disco $Disco
        $alvo = Join-Path $Disco 'PS3_GAME'
        $real = Destino-Real $alvo
        $pgCheio = [IO.Path]::GetFullPath($pg).TrimEnd('\').ToLowerInvariant()
        if (-not $real -or [IO.Path]::GetFullPath($real).TrimEnd('\').ToLowerInvariant() -eq $pgCheio -or
            -not (Test-Path -LiteralPath (Join-Path $real 'USRDIR') -PathType Container)) {
            throw ("o PS3_GAME da pasta escolhida não leva ao jogo: $(Descrever-Atalhos $alvo). " +
                   'No launcher, clique em "Escolher o disco de novo" e escolha o arquivo do jogo (.7z, .zip, .rar ou .iso) ' +
                   'ou a pasta onde ele foi extraído (a que tem PS3_GAME com USRDIR dentro).')
        }
        Conferir-Regiao $real
        Ligar-Disco $pg $real
        Msg "disco ligado de novo: $real"
    }
    Conferir-Arquivos (Pasta-Do-Disco $pg)
    # 18/11: o disco ligado agora é de uma versão e o update instalado é de outra (o jogador trocou o americano pelo
    # europeu, ou o contrário, com o jogo já gerado): a etapa do jogo é refeita para instalar o update da versão
    $idAgora = Id-Disco (Pasta-Do-Disco $pg)
    if ($idAgora -and $VERSOES.Contains($idAgora)) {
        Usar-Versao $idAgora
        if (-not (Test-Path -LiteralPath (Join-Path $R "vfs\game\$idAgora\USRDIR\GOWA.SELF"))) {
            Msg "o update instalado não é o da versão do disco ($idAgora): a etapa do jogo será refeita"
            Remove-Item -LiteralPath (Join-Path $OUT '2_jogo.ok') -Force -ErrorAction SilentlyContinue
        }
    }
}
# reports 621/717/826 (mesmo jogador, carregamento infinito com tela preta): a pasta escolhida como update era uma
# BCUS98232 do RPCS3 com o jogo inteiro dentro (ARCHIVES + GAME.PSARC, SHELL.PSARC...), e a cópia levou tudo para o
# vfs; o jogo procura a lista de pacotes (ARCHIVES) primeiro no HDD e passava a carregar os pacotes de lá em vez do
# disco. O USRDIR do update 1.04 oficial só tem EBOOT.BIN, GOWA.SELF, PATCHES, TLOUCOUNTDOWN.SELF e TPPS*.PSARC
# (lista do pacote: pkg_extract.py): o resto vai para uma pasta ao lado (não é apagado), em toda geração, para
# consertar também as instalações já feitas.
# 03/11 noite: a 1a versão esquecia o TLOUCOUNTDOWN.SELF (do update oficial) e o tirava da pasta; um arquivo oficial
# que esteja em vfs\fora_do_update volta para o lugar.
function Oficial-Update([string]$n) { ($n -in @('EBOOT.BIN', 'GOWA.SELF', 'PATCHES', 'TLOUCOUNTDOWN.SELF')) -or ($n -like 'TPPS*.PSARC') }
function Limpar-Update-Vfs {
    $u = Join-Path $R "vfs\game\$($script:TITULO)\USRDIR"
    if (-not (Test-Path -LiteralPath $u -PathType Container)) { return }
    $fora = Join-Path $R 'vfs\fora_do_update'
    if (Test-Path -LiteralPath $fora -PathType Container) {
        foreach ($f in @(Get-ChildItem -LiteralPath $fora -Recurse -File -Force -ErrorAction SilentlyContinue |
                         Where-Object { (Oficial-Update $_.Name) -and -not (Test-Path -LiteralPath (Join-Path $u $_.Name)) })) {
            Move-Item -LiteralPath $f.FullName -Destination $u -Force
            Msg "$($f.Name) é do update 1.04 oficial: devolvido à pasta do update"
        }
    }
    $sobra = @(Get-ChildItem -LiteralPath $u -Force -ErrorAction SilentlyContinue | Where-Object { -not (Oficial-Update $_.Name) })
    if (-not $sobra.Count) { return }
    $lado = Join-Path $R ('vfs\fora_do_update\' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    New-Item -ItemType Directory -Force $lado | Out-Null
    foreach ($s in $sobra) { Move-Item -LiteralPath $s.FullName -Destination $lado -Force }
    Msg ("a pasta do update tinha $($sobra.Count) arquivo(s) que não são do update 1.04 (ex.: $($sobra[0].Name)), e o jogo " +
         "os carregava no lugar dos do disco: movidos para $lado")
}
Limpar-Update-Vfs
Etapa '2_jogo' {
    $Disco = Achar-Disco $Disco
    Msg "disco: $Disco"
    $vfs = Join-Path $R 'vfs'
    New-Item -ItemType Directory -Force $vfs | Out-Null
    $pg = Join-Path $vfs 'PS3_GAME'
    # junção para o PS3_GAME do disco, sem copiar 34 GB (ou o espelho de links físicos, num PC onde a junção não
    # abre: ver Ligar-Disco); refeita a cada geração (o disco pode ter mudado de lugar), sempre para a pasta real e
    # conferida antes de desfazer a atual (ver Destino-Real acima). rmdir numa junção apaga só a junção.
    $real = Destino-Real (Join-Path $Disco 'PS3_GAME')
    if (-not $real -or -not (Test-Path -LiteralPath (Join-Path $real 'USRDIR') -PathType Container)) {
        throw "o PS3_GAME da pasta escolhida não leva ao jogo: $(Descrever-Atalhos (Join-Path $Disco 'PS3_GAME')). Escolha o arquivo do jogo (.7z, .zip, .rar ou .iso) ou a pasta onde ele foi extraído."
    }
    Conferir-Regiao $real
    Ligar-Disco $pg $real
    Conferir-Arquivos (Pasta-Do-Disco $pg)

    # o update escolhido (ver Achar-Update); se não for o 1.04, o gerador baixa o oficial, como no Automático
    $upd = ''
    if ($Update -ne 'auto') {
        $u = Achar-Update $Update
        if ($u.caminho -and $u.caminho -match '\.pkg$') {
            $tmp = Extrair-Pkg $u.caminho
            $m = Motivo-Update $tmp
            $u = if ($m) { @{ motivo = "o .pkg $m" } } else { @{ caminho = $tmp } }
        }
        if ($u.caminho) {
            $upd = $u.caminho
            Msg "update: $upd"
        } else {
            Msg "o update escolhido ($Update) não serve: $($u.motivo). Baixando o update 1.04 oficial no lugar dele (no launcher, deixe o update em Automático para não ver este aviso)"
            $Update = 'auto'
        }
    }
    if ($Update -eq 'auto') {
        $Update = Join-Path $R "dl\$($script:TITULO)_update_1.04.pkg"
        if (-not (Test-Path -LiteralPath $Update) -or (Get-FileHash -LiteralPath $Update -Algorithm SHA1).Hash.ToLower() -ne $UPDATE_SHA1) {
            Msg 'baixando o update 1.04 oficial do servidor da PlayStation (235 MB)'
            # report 1057 (10/11): o servidor da Sony fechou a conexão sem resposta (curl 52) mesmo depois das novas
            # tentativas; o jogador baixa pelo navegador e escolhe o arquivo no launcher (o gerador aceita o .pkg)
            try { Baixar $UPDATE_URL $Update }
            catch {
                # reports 1314 e 1315 (17/11): o endereço http respondeu 403 (em algumas redes o provedor ou o antivírus
                # barra um .pkg por http). O mesmo arquivo por https: o certificado desse servidor da Sony não é dos que
                # o Windows conhece, então a conferência dele fica desligada -- quem garante o arquivo é o SHA-1 abaixo.
                $erroHttp = $_.Exception.Message
                $veio = $false
                $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
                if ($curl) {
                    Msg "o endereço http do update falhou ($erroHttp); tentando por https"
                    $part = "$Update.part"
                    Remove-Item -LiteralPath $part -ErrorAction SilentlyContinue
                    try {
                        $cod = Curl-Com-Progresso $curl.Source ($UPDATE_URL -replace '^http:', 'https:') $part '-k'
                        if ($cod -eq 0) { Move-Item -LiteralPath $part -Destination $Update -Force; $veio = $true }
                    } catch { }
                }
                if (-not $veio) {
                throw ("não deu para baixar o update 1.04 do servidor da PlayStation ($erroHttp). Baixe-o " +
                       "pelo navegador neste endereço: $UPDATE_URL -- e, no launcher, escolha esse arquivo .pkg como update " +
                       '(ou ponha o .pkg na pasta do disco do jogo) e gere de novo.')
                }
            }
        }
        if ((Get-FileHash -LiteralPath $Update -Algorithm SHA1).Hash.ToLower() -ne $UPDATE_SHA1) {
            Remove-Item -LiteralPath $Update -Force
            throw 'o update baixado não confere (SHA-1); rode de novo'
        }
        $upd = Extrair-Pkg $Update
    }
    if (-not (Test-Path (Join-Path $upd 'USRDIR\GOWA.SELF'))) { throw "não achei USRDIR\GOWA.SELF no update ($upd)" }
    $dst = Join-Path $vfs "game\$($script:TITULO)"
    cmd /c "robocopy `"$upd`" `"$dst`" /E /NFL /NDL /NJH /NJS /NP >> `"$LOG`" 2>&1"
    if ($LASTEXITCODE -ge 8) { throw "falhou a cópia do update (robocopy $LASTEXITCODE)" }
    Limpar-Update-Vfs

    $jogo = Join-Path $R 'jogo'
    New-Item -ItemType Directory -Force $jogo | Out-Null
    Copy-Item (Join-Path $upd 'USRDIR\EBOOT.BIN'), (Join-Path $upd 'USRDIR\GOWA.SELF') $jogo -Force
    $ch = $ChavesRpcs3
    $baixar = ''
    if (-not $ch) { $ch = Join-Path $R 'dl\rpcs3_chaves'; $baixar = '--baixar' }
    $un = Join-Path $R 'scripts\gpl\unself.py'
    Exec $LOG "$PYC `"$un`" `"$jogo\EBOOT.BIN`" `"$jogo\EBOOT.elf`" --vault `"$ch`" $baixar"
    Exec $LOG "$PYC `"$un`" `"$jogo\GOWA.SELF`" `"$jogo\GOWA.elf`" --vault `"$ch`" --klic-de `"$jogo\EBOOT.elf`""
    $h = (Get-FileHash "$jogo\GOWA.elf" -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $SHA_GOWA) { throw "GOWA.elf diferente do esperado (sha256 $h). O port só serve para o update 1.04 das versões BCUS98232, BCES01741 e BCES01742." }
}

# ---------------------------------------------------------------------------- firmware (libsre por LLE)
Etapa '3_firmware' {
    $fw = Join-Path $R 'fw'; $lle = Join-Path $fw 'lle'
    New-Item -ItemType Directory -Force $lle | Out-Null
    $ch = $ChavesRpcs3; if (-not $ch) { $ch = Join-Path $R 'dl\rpcs3_chaves' }
    function Pup-Oficial {
        $pup = Join-Path $R 'dl\PS3UPDAT.PUP'
        if (-not (Test-Path -LiteralPath $pup)) {
            $lista = Join-Path $R 'dl\ps3-updatelist.txt'
            # report 1394 (20/11): o servidor de atualização do PS3 respondeu 403 para um jogador; tenta as outras regiões
            # e, se nenhuma servir, a mensagem diz o que fazer
            $erro = $null
            foreach ($reg in $PUP_REGIOES) {
                try {
                    Baixar (Pup-Lista $reg) $lista | Out-Null
                    $url = [regex]::Match((Get-Content $lista -Raw), 'CDN=([^;\s]+/PS3UPDAT\.PUP)').Groups[1].Value
                    if (-not $url) { throw "a lista de atualização do PS3 ($reg) não trouxe o PS3UPDAT.PUP" }
                    Msg "baixando o firmware oficial do PS3 (PS3UPDAT.PUP, ~200 MB) de $url"
                    Baixar $url $pup | Out-Null
                    $erro = $null; break
                } catch {
                    $erro = ($_.Exception.Message -split "`n")[0]
                    Remove-Item -LiteralPath $pup -Force -ErrorAction SilentlyContinue
                    Msg "o servidor de atualização do PS3 ($reg) não serviu ($erro); tentando outra região"
                }
            }
            if ($erro) {
                throw ("o servidor de atualização do PS3 não deixou baixar o firmware neste PC ($erro). " +
                       "Baixe o PS3UPDAT.PUP pelo navegador, no site da PlayStation (PS3 > atualização do software do sistema), " +
                       "escolha esse arquivo no campo Firmware do launcher e gere de novo.")
            }
        }
        $pup
    }
    # o libsre.prx a partir de uma pasta com o firmware instalado (RPCS3), do PS3UPDAT.PUP ou de um libsre.sprx
    function Libsre-De($origem) {
        $sprx = $origem
        if (Test-Path -LiteralPath $origem -PathType Container) {
            $sprx = Get-ChildItem -LiteralPath $origem -Recurse -Filter libsre.sprx -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
            if (-not $sprx) { throw "não achei libsre.sprx em $origem" }
        } elseif ($origem -match '\.pup$') {
            # o arquivo do site da PlayStation: o libsre.sprx sai dos pacotes do dev_flash de dentro dele
            $sprx = Join-Path $fw 'libsre.sprx'
            Exec $LOG "$PYC `"$R\scripts\gpl\pup_libsre.py`" `"$origem`" `"$sprx`" --vault `"$ch`" --baixar"
        } elseif (-not (Test-Path -LiteralPath $origem -PathType Leaf)) {
            throw "$origem não existe"
        }
        Exec $LOG "$PYC `"$R\scripts\gpl\unself.py`" `"$sprx`" `"$fw\libsre.prx`" --vault `"$ch`" --baixar"
        $h = (Get-FileHash "$fw\libsre.prx" -Algorithm SHA256).Hash.ToLower()
        if ($h -ne $SHA_LIBSRE) { throw "libsre.prx diferente do esperado (sha256 $h)" }
    }
    # reports 111, 113, 124 e 127 (27/10): no campo "Firmware" do launcher escolheram a pasta do jogo, a PKGDIR, um
    # PS3GAME que não existe ou um libsre de outra versão. O que foi escolhido e não serve vira só um aviso, e o
    # gerador usa o firmware oficial, que é o padrão.
    $feito = $false
    if ($Firmware -ne 'auto') {
        try { Libsre-De $Firmware; $feito = $true }
        catch { Msg "o firmware escolhido não serviu ($(($_.Exception.Message -split "`n")[0])); usando o firmware oficial do PS3" }
    }
    if (-not $feito) {
        # report 1398 (20/11): um dl\PS3UPDAT.PUP que não era o firmware oficial inteiro ("não achei o libsre.sprx no
        # PUP") era reaproveitado a cada geração; ele é apagado e o oficial baixado de novo, uma vez
        try { Libsre-De (Pup-Oficial) }
        catch {
            $velho = Join-Path $R 'dl\PS3UPDAT.PUP'
            if (-not (Test-Path -LiteralPath $velho)) { throw }
            Msg "o PS3UPDAT.PUP baixado antes não serviu ($(($_.Exception.Message -split "`n")[0])); baixando de novo"
            Remove-Item -LiteralPath $velho -Force
            Libsre-De (Pup-Oficial)
        }
    }
    Push-Location $ENG
    try {
        Exec $LOG "$ENGINE_BIN\ppu_prx.exe `"$fw\libsre.prx`" --base 0x30000000 --output `"$lle`""
        Exec $LOG "$ENGINE_BIN\ppu_prx.exe `"$fw\libsre.prx`" --symbol libsre --out `"$lle\libsre_exports.c`" --json `"$lle\libsre_exports_c.json`""
        Exec $LOG "$PYC `"$R\scripts\libsre_stubs_json.py`" `"$lle\libsre_imports.json`" `"$lle\libsre_hle_stubs.json`""
        Exec $LOG "$ENGINE_BIN\ppu_traduz.exe `"$lle\libsre_image.bin`" --raw --base 0x30000000 --toc 0x30039AB0 --code-end 0x3001DB18 --symbol-prefix libsre_ --functions `"$lle\libsre_functions.json`" --hle-stubs `"$lle\libsre_hle_stubs.json`" -o `"$lle\recomp`""
    } finally { Pop-Location }
    $pl = Join-Path $R 'port\lle_libsre'
    New-Item -ItemType Directory -Force $pl | Out-Null
    Copy-Item "$lle\recomp\ppu_recomp_000.cpp" "$pl\libsre_recomp.cpp" -Force
    Copy-Item "$lle\recomp\ppu_recomp.h", "$lle\libsre_exports.c" $pl -Force
}

# ---------------------------------------------------------------------------- PPU
Etapa '4_ppu' {
    $o = Join-Path $R 'out'
    Push-Location $ENG
    try {
        Exec $LOG "$ENGINE_BIN\ppu_carrega.exe `"$R\jogo\GOWA.elf`" -o `"$o`""
        Exec $LOG "$ENGINE_BIN\ppu_traduz.exe `"$R\jogo\GOWA.elf`" --functions `"$o\GOWA.functions.json`" --hle-stubs `"$o\GOWA.imports.json`" --code-end 0x661C14 --chunks 48 --insn-hooks `"$R\dados\ganchos_ppu.json`" --output `"$R\port\recompiled`" -j $Jobs"
        Exec $LOG "$ENGINE_BIN\ppu_nids.exe --all --out `"$R\port\recompiled\ppu_hle_nids.cpp`""
    } finally { Pop-Location }
    Exec $LOG "$PYC `"$R\scripts\ppu_preambulo.py`""
    Exec $LOG "$PYC `"$R\scripts\ppu_restrict.py`" aplicar"
    Exec $LOG "$PYC `"$R\scripts\remendos_ppu.py`" aplicar"
    Exec $LOG "$PYC `"$R\scripts\sonda.py`" por func_001C05A4 loc_0039C710 loc_00415914 func_00415120"
    Exec $LOG "$PYC `"$R\scripts\gerar_imports_inc.py`""
    Set-Content -LiteralPath $marcaLifter -Value (Md5-Lifter) -Encoding ASCII
}

# ---------------------------------------------------------------------------- SPU
Etapa '5_spu' {
    $s = Join-Path $R 'scripts'
    # recomeça do zero: os passes de desempenho guardam backups .sem_* e não podem rodar
    # por cima de código já otimizado (o gowanat_tspm é código nosso, do repositório)
    Get-ChildItem (Join-Path $R 'port\spu') -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'gowanat_tspm' } | Remove-Item -Recurse -Force
    # a ferramenta é dona da pasta de saída inteira (substitui a cada execução): gera à parte e copia
    $sw = Join-Path $R 'out\spu_workloads'
    # report 128: a pasta de uma geração anterior sem permissão de leitura (criada como outro usuário ou como
    # administrador): apaga para refazer; se nem isso der, diz o que fazer
    if (Test-Path -LiteralPath $sw) {
        try { $null = Get-ChildItem -LiteralPath $sw -ErrorAction Stop }
        catch {
            Msg "a pasta $sw de uma geração anterior não abre ($($_.Exception.Message)); apagando para refazer"
            SemExcecao { cmd /c "icacls `"$sw`" /reset /t /c /q 2>&1" } | Out-Null
            SemExcecao { cmd /c "rmdir /s /q `"$sw`" 2>&1" } | Out-Null
            # reports 279 e 288: nem assim sai (dono é outro usuário/administrador): gera numa pasta nova ao lado
            # (a ferramenta só escreve aqui e o resultado é copiado para port\spu)
            $n = 2
            while ((Test-Path -LiteralPath $sw) -and
                   -not $(try { $null = Get-ChildItem -LiteralPath $sw -ErrorAction Stop; $true } catch { $false })) {
                if ($n -gt 9) {
                    throw ("a pasta $sw ficou sem permissão (foi criada por outro usuário ou como administrador). " +
                           'Apague a pasta out dentro da pasta do port pelo Explorer (ele pede a permissão) e gere de novo.')
                }
                $sw = Join-Path $R "out\spu_workloads$n"
                $n++
            }
            Msg "gerando em $sw"
        }
    }
    Exec $LOG "$ENGINE_BIN\spu_workloads.exe --input `"$R\jogo\GOWA.elf`" --input `"$R\fw\libsre.prx`" --lifted `"$sw`" --out `"$sw\spu_workloads.c`" --constructor --allow-partial"
    if (-not (Test-Path -LiteralPath "$sw\spu_workloads.c" -PathType Leaf)) { Falha-Sem-Saida "spu_workloads.exe -> $sw\spu_workloads.c" }
    cmd /c "robocopy `"$sw`" `"$R\port\spu`" /E /NFL /NDL /NJH /NJS /NP >> `"$LOG`" 2>&1"
    if ($LASTEXITCODE -ge 8) { throw "falhou a cópia de $sw (robocopy $LASTEXITCODE)" }
    Exec $LOG "$PYC `"$s\lift_gowa_jobmods.py`""
    Exec $LOG "$PYC `"$s\lift_gowa_pm.py`""
    Exec $LOG "$PYC `"$s\lift_gowa_tspm.py`""
    Exec $LOG "$PYC `"$s\lift_gowa_syssrv.py`""
    Exec $LOG "$PYC `"$s\lift_gowa_plugins.py`" `"$R\dados\plugins_getcode_edge_cap16.txt`""
    Exec $LOG "$PYC `"$s\lift_gowa_plugins.py`" `"$R\dados\plugins_getcode_w11.txt`" --wids 11 --naofolha --inc `"$R\port\gowa_plugins_w11.inc`" --tabela g_gowa_plugin_fns_w11"
    $hot = Join-Path $R 'port\gowa_jobmods_hot.inc'
    $utf8 = New-Object System.Text.UTF8Encoding($false)   # sem BOM: o .inc entra no meio de um .cpp
    [IO.File]::WriteAllText($hot, ("/* GERADO por gerar.ps1 + scripts/folhas_spu.py: funções folha seguras dos módulos de job`n" +
        " * que ficam interpretados (GOWA_JOBLIFT_HOT). va, LS, bytes da função. */`n" +
        "static const struct { uint32_t va, ls, len; } g_gowa_hot[] = {`n"), $utf8)
    Exec $LOG "$PYC `"$s\folhas_spu.py`" `"$R\port\spu\gowajm_006FC080\spu_recomp.c`" gowajm_006FC080_ --inc 6FC080 `"$hot`""
    [IO.File]::AppendAllText($hot, "};`n", $utf8)
    # obrigatório: o boot liga GOWA_SPU_NUM_REMAP=3 (a 7ª SPU se vê como outra nas listas de
    # job do WWS); sem este passe os números colidem e o jogo para esperando um job
    Exec $LOG "$PYC `"$s\spu_num_remap.py`" aplicar"
    Exec $LOG "$PYC `"$s\guarda_avx512.py`" aplicar"
    # passes de desempenho (núcleos vetoriais, luz do EDGE na GPU, saltos diretos...)
    if (-not $SemOtimizar) { Exec $LOG "$PYC `"$s\otimizar.py`"" }
    Set-Content -LiteralPath $marcaSpu -Value (Md5-Spu) -Encoding ASCII
}

# ---------------------------------------------------------------------------- compilar
# A versão da build (30/10, pedido do usuário): GOWA_BUILD=auto|portatil|nativa (a opção do launcher; o -Build da
# linha de comando, se dado, vale mais). auto = portátil (desde 02/11; antes: AVX-512 -> nativa), nativa só por escolha
# (x86-64-v3); processador sem nome comercial -> portátil. Trocar de versão recompila (as etapas 6 e 7 voltam).
# Se a nativa não compilar, a geração cai para a portátil com aviso. O resultado vai para port\build.txt
# (escolhida/usada/pasta/exe/motivo, uma chave=valor por linha): o launcher abre esse exe e manda no report.
$llvm = Join-Path $VS 'VC\Tools\Llvm\x64\bin'
$escolha = if ($PSBoundParameters.ContainsKey('Build')) { $Build } elseif ($env:GOWA_BUILD) { $env:GOWA_BUILD.Trim().ToLower() } else { 'auto' }
if ($escolha -eq 'avx512') { $escolha = 'nativa' }
if ($escolha -notin @('auto', 'portatil', 'nativa', 'compativel')) { Msg "GOWA_BUILD='$escolha' não existe (auto, portatil, nativa, compativel): usando auto"; $escolha = 'auto' }
$motivo = ''
if ($escolha -eq 'auto') {
    # 02/11 (pedido do usuário): o automático é sempre a portátil (AVX2), a build que quase todos os jogadores usam e a
    # que a tradução valida; a nativa (AVX-512) fica só por escolha, até ser validada à parte (reports 728/743: riscos
    # e manchas num Ryzen 9700X com a nativa, também sem o EDGE nativo). Todo processador com AVX-512 roda a AVX2.
    $alvo = 'portatil'; $motivo = 'automático: portátil (AVX2)'
    # reports 461/462: "Genuine Intel(R) CPU 0000 @ 2.60GHz" (amostra de engenharia, não se identifica) anuncia AVX-512
    # e o -march=native liga o que a CPUID diz; o jogo fechou com 0xC000001D (instrução ilegal) logo que as SPUs
    # começaram. Processador que não diz o nome comercial fica com a build portátil (AVX2), a que todos os outros usam.
    $nomeCpu = "$((Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).Name)".Trim()
    if ($alvo -eq 'nativa' -and $nomeCpu -match '^Genuine Intel\(R\) CPU|\b0000 @') {
        Msg "processador sem nome comercial ($nomeCpu, amostra de engenharia): build portátil (AVX2) em vez da nativa"
        $alvo = 'portatil'; $motivo = 'automático: processador sem nome comercial (amostra de engenharia)'
    }
} else { $alvo = $escolha; $motivo = 'escolhida pelo jogador' }
# 11/11: sem AVX2, só a compatível roda (a portátil e a nativa fechariam com instrução ilegal)
if ($script:SemAvx2) { $alvo = 'compativel'; $motivo = 'processador sem AVX2: versão compatível (mais lenta)' }
# sem AVX-512: x86-64-v3 (AVX2), a build testada nos PCs de teste, e não -march=native: tira uma variável dos
# defeitos gráficos vistos num Ryzen 5 5600X (cores de vértice e texturas erradas) enquanto a causa é investigada
function Pasta-Build([string]$a) { if ($a -eq 'nativa') { 'build_native' } elseif ($a -eq 'compativel') { 'build_x86-64-v2rz' } else { 'build_v3rz' } }
function Args-Build([string]$a) { if ($a -eq 'nativa') { 'native' } elseif ($a -eq 'compativel') { 'x86-64-v2 rz' } else { 'x86-64-v3 rz' } }
function Nome-Build([string]$pasta) { if ($pasta -eq 'build_native') { 'nativa' } elseif ($pasta -eq 'build_x86-64-v2rz') { 'compativel' } else { 'portatil' } }
$bdir = Pasta-Build $alvo
# a geração anterior: com a mesma escolha e o exe dela no lugar, fica a build usada (inclusive a portátil que
# substituiu uma nativa que não compilou); escolha diferente ou exe sumido, compila de novo
$infoBuild = Join-Path $R 'port\build.txt'
$antes = @{}
if (Test-Path $infoBuild) { foreach ($l in (Get-Content -LiteralPath $infoBuild -Encoding UTF8)) { if ($l -match '^(\w+)=(.*)$') { $antes[$matches[1]] = $matches[2] } } }
# (só a nativa aceita outra pasta: a portátil que a substituiu; um Automático que antes dava a nativa passa à portátil)
if ($antes['escolhida'] -eq $escolha -and $antes['pasta'] -and ($antes['pasta'] -eq $bdir -or $alvo -eq 'nativa') -and
    (Test-Path (Join-Path $R "port\$($antes['pasta'])\gowa.exe"))) {
    $bdir = $antes['pasta']; $alvo = Nome-Build $bdir
    if ($antes['motivo']) { $motivo = $antes['motivo'] }
} elseif (-not (Test-Path (Join-Path $R "port\$bdir\gowa.exe")) -or ($antes['pasta'] -and $antes['pasta'] -ne $bdir)) {
    if (Test-Path (Join-Path $OUT '6_compilar.ok')) { Msg "versão da build: $alvo (outra que a anterior): compilando de novo" }
    Remove-Item -LiteralPath (Join-Path $OUT '6_compilar.ok'), (Join-Path $OUT '7_jogar.ok') -Force -ErrorAction SilentlyContinue
}
# report 508: arquivos com data no futuro (zip extraído num fuso a oeste de quem o fez, relógio acertado no meio da
# geração) deixam o build.ninja sempre mais velho que as entradas dele, e o ninja reconfigura até desistir
# ("manifest 'build.ninja' still dirty after 100 tries"). Traz essas datas para agora; devolve quantos arquivos.
function Corrigir-Datas {
    $agora = Get-Date; $n = 0
    foreach ($p in 'port', 'engine', 'scripts') {
        # report 1147: as pastas também (o CMake confere as pastas dos GLOB com CONFIGURE_DEPENDS)
        Get-ChildItem -LiteralPath (Join-Path $R $p) -Recurse -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -gt $agora.AddMinutes(1) } |
            ForEach-Object { try { $_.LastWriteTime = $agora; $n++ } catch { } }
    }
    return $n
}
# reports 536/537/559/560/563: o launcher extrai a atualização com a data do commit, e um commit publicado horas
# depois fica mais velho que os .obj de uma geração feita nesse meio-tempo; o ninja não recompila o arquivo novo e o
# link junta objetos de versões diferentes (símbolo indefinido, ou pior, código velho que liga). O conteúdo de cada
# fonte do repositório fica anotado na pasta da build depois de compilar; o que mudou desde então vai para agora.
# Sem a anotação (build de antes desta correção), todos vão para agora: uma compilação completa, uma vez.
function Fontes-Repo {
    $p = Join-Path $R 'port'
    @(Get-ChildItem -LiteralPath $p -File -Force -ErrorAction SilentlyContinue) +
    @(Get-ChildItem -LiteralPath (Join-Path $p 'edge') -Recurse -File -Force -ErrorAction SilentlyContinue) +
    @(Get-ChildItem -LiteralPath (Join-Path $p 'spu') -Directory -Filter 'gowanat_*' -Force -ErrorAction SilentlyContinue |
      ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue }) +
    @(Get-ChildItem -LiteralPath $ENG -Recurse -File -Force -ErrorAction SilentlyContinue) +
    @(Get-ChildItem -LiteralPath (Join-Path $R 'scripts') -Recurse -File -Force -ErrorAction SilentlyContinue)
}
function Hashes-Fontes {
    $md5 = [Security.Cryptography.MD5]::Create(); $h = @{}
    try {
        foreach ($f in Fontes-Repo) {
            try {
                $b = [IO.File]::ReadAllBytes($f.FullName)
                $h[$f.FullName.Substring($R.Length).TrimStart('\')] = [BitConverter]::ToString($md5.ComputeHash($b)).Replace('-', '')
            } catch { }
        }
    } finally { $md5.Dispose() }
    return $h
}
function Atualizar-Datas-Fontes([string]$bd) {
    $pasta = Join-Path $R "port\$bd"
    if (-not (Test-Path (Join-Path $pasta 'build.ninja'))) { return 0 }   # build nova: o ninja compila tudo
    $anot = @{}
    $arq = Join-Path $pasta 'fontes_md5.txt'
    if (Test-Path $arq) {
        foreach ($l in [IO.File]::ReadAllLines($arq)) { if ($l -match '^([0-9A-F]{32}) (.+)$') { $anot[$matches[2]] = $matches[1] } }
    }
    $agora = Get-Date; $n = 0
    foreach ($kv in (Hashes-Fontes).GetEnumerator()) {
        if ($anot[$kv.Key] -ne $kv.Value) {
            try { (Get-Item -LiteralPath (Join-Path $R $kv.Key) -Force).LastWriteTime = $agora; $n++ } catch { }
        }
    }
    return $n
}
function Anotar-Fontes([string]$bd) {
    $linhas = foreach ($kv in (Hashes-Fontes).GetEnumerator()) { "$($kv.Value) $($kv.Key)" }
    try { [IO.File]::WriteAllLines((Join-Path $R "port\$bd\fontes_md5.txt"), [string[]]@($linhas), (New-Object Text.UTF8Encoding $false)) } catch { }
}
# report 538: um .obj zerado (o PC desligou ou travou no meio da compilação) é mais novo que o fonte e o ninja não o
# refaz; o llvm-lib para em "unknown machine: 0" e o lld-link o lê como vazio (símbolo indefinido). Um .obj de
# verdade começa com a máquina (x64) ou com a assinatura do bigobj; quatro bytes zero é arquivo perdido.
function Apagar-Obj-Zerados([string]$bd) {
    $n = 0; $b = New-Object byte[] 4
    # (o -Include não vale com -LiteralPath no PowerShell 5.1: o filtro é pela extensão)
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $R "port\$bd") -Recurse -File -Force -ErrorAction SilentlyContinue |
                     Where-Object { $_.Extension -eq '.obj' -or $_.Extension -eq '.lib' })) {
        $ruim = $f.Length -lt 4
        if (-not $ruim) {
            try {
                $fs = [IO.File]::OpenRead($f.FullName)
                try { $null = $fs.Read($b, 0, 4) } finally { $fs.Dispose() }
                $ruim = ($b[0] -eq 0 -and $b[1] -eq 0 -and $b[2] -eq 0 -and $b[3] -eq 0)
            } catch { }
        }
        if ($ruim) { try { Remove-Item -LiteralPath $f.FullName -Force; $n++ } catch { } }
    }
    return $n
}
# o texto apareceu no $LOG depois do byte $de (só a saída da última tentativa)
function Novo-No-Log([long]$de, [string]$texto) {
    try {
        $fs = New-Object IO.FileStream($LOG, 'Open', 'Read', 'ReadWrite')
        try { $null = $fs.Seek($de, 'Begin'); $s = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
        return $s.Contains($texto)
    } catch { return $false }
}
# o kernel32.lib de algum Windows SDK 10/11 (o que o vcvars64.bat procura)
function Tem-SdkWindows {
    return [bool](Get-ChildItem -Path "${env:ProgramFiles(x86)}\Windows Kits\10\Lib\*\um\x64\kernel32.lib" -ErrorAction SilentlyContinue)
}
# uma build (os passos de antes: SDK/CMake que faltam, -j2 se o ninja parar); devolve se o gowa.exe saiu
function Compilar-Build([string]$a) {
    $bd = Pasta-Build $a; $ba = Args-Build $a
    if ($a -eq 'nativa' -and $env:GOWA_TESTE_NATIVA_FALHA -eq '1') { Msg 'teste: a nativa "falhou" (GOWA_TESTE_NATIVA_FALHA)'; return $false }
    Msg "build: $a (código SPU com $(if ($a -eq 'portatil') { '-march=x86-64-v3, contas de float em para-zero' } elseif ($a -eq 'compativel') { '-march=x86-64-v2 (sem AVX2), contas de float em para-zero' } else { '-march=native' }))"
    $env:GOWA_JOBS = "$Jobs"
    $exe = Join-Path $R "port\$bd\gowa.exe"
    $nf = Corrigir-Datas
    if ($nf -gt 0) { Msg "$nf arquivo(s) com data no futuro (relógio ou fuso do zip): data corrigida para agora" }
    $nm = Atualizar-Datas-Fontes $bd
    if ($nm -gt 0) { Msg "$nm arquivo(s) do código mudaram desde a última compilação: serão compilados de novo" }
    $nz = Apagar-Obj-Zerados $bd
    if ($nz -gt 0) { Msg "$nz arquivo(s) da compilação anterior estavam corrompidos (zerados): serão compilados de novo" }
    # o build_portatil.cmd sai com 0 mesmo quando o ninja falha, e o ninja não apaga o gowa.exe de antes: numa
    # atualização, um erro de compilação deixava o exe velho e a etapa dizia "ok". O exe de antes fica de lado e só
    # volta se a compilação não gerar outro (o jogo continua jogável e a etapa mostra o erro).
    $ant = Join-Path $R "port\$bd\gowa_anterior.exe"
    # report 1063: a pasta do jogo mudou de disco (C: -> E:) e a configuração do CMake da build ainda apontava para o
    # lugar antigo (VerifyGlobs.cmake "Not a file"). Uma build de outra pasta é refeita do zero; o exe fica de lado.
    $cache = Join-Path $R "port\$bd\CMakeCache.txt"
    if (Test-Path -LiteralPath $cache) {
        $lin = Select-String -LiteralPath $cache -Pattern '^CMAKE_CACHEFILE_DIR:INTERNAL=(.*)$' | Select-Object -First 1
        $aqui = (Join-Path $R "port\$bd") -replace '\\', '/'
        if ($lin -and ($lin.Matches[0].Groups[1].Value.TrimEnd('/') -ne $aqui.TrimEnd('/'))) {
            Msg "a compilação anterior foi feita em outra pasta ($($lin.Matches[0].Groups[1].Value)): compilando do zero aqui"
            if (Test-Path $exe) { Move-Item -LiteralPath $exe -Destination (Join-Path $R "port\gowa_anterior_$bd.exe") -Force }
            Remove-Item -LiteralPath (Join-Path $R "port\$bd") -Recurse -Force -ErrorAction SilentlyContinue
            $sal = Join-Path $R "port\gowa_anterior_$bd.exe"
            if (Test-Path $sal) { $null = New-Item -ItemType Directory -Force (Join-Path $R "port\$bd"); Move-Item -LiteralPath $sal -Destination $exe -Force }
        }
    }
    if (Test-Path $exe) { Move-Item -LiteralPath $exe -Destination $ant -Force }
    $l0 = (Get-Item -LiteralPath $LOG).Length
    Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
    # report 1063: a configuração do CMake ficou corrompida (geração interrompida: VerifyGlobs.cmake ausente, "rebuilding
    # build.ninja: subcommand failed"); a pasta da build some e configura de novo uma vez
    if (-not (Test-Path $exe) -and ((Novo-No-Log $l0 'VerifyGlobs.cmake') -or (Novo-No-Log $l0 'rebuilding ''build.ninja'': subcommand failed') -or
                                    (Novo-No-Log $l0 'rebuilding build.ninja: subcommand failed'))) {
        Msg 'a configuração da compilação anterior estava corrompida: apagando a pasta da build e compilando de novo'
        Remove-Item -LiteralPath (Join-Path $R "port\$bd") -Recurse -Force -ErrorAction SilentlyContinue
        Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
    }
    # o laço do ninja mesmo assim (relógio do Windows muito errado, ou datas que não deu para corrigir): a pasta da
    # build some e configura de novo uma vez
    if (-not (Test-Path $exe) -and (Novo-No-Log $l0 'still dirty after')) {
        Msg 'o ninja não parou de reconfigurar (datas dos arquivos): apagando a pasta da build e compilando de novo'
        $null = Corrigir-Datas
        Remove-Item -LiteralPath (Join-Path $R "port\$bd") -Recurse -Force -ErrorAction SilentlyContinue
        $l1 = (Get-Item -LiteralPath $LOG).Length
        Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
        # report 1147 (13/11): nem assim -- a data no futuro estava fora das pastas do jogo (os arquivos do CMake do
        # Visual Studio, instalado com o relógio errado) ou o relógio do Windows está muito atrás. Sem a regra que refaz
        # o build.ninja, o ninja não tem o que comparar: o build_portatil.cmd configura de novo a cada compilação.
        if (-not (Test-Path $exe) -and (Novo-No-Log $l1 'still dirty after')) {
            Msg ('o ninja continuou preso (algum arquivo com data no futuro fora da pasta do jogo, ou o relógio do ' +
                 'Windows atrasado): compilando sem a reconfiguração automática do ninja')
            Remove-Item -LiteralPath (Join-Path $R "port\$bd") -Recurse -Force -ErrorAction SilentlyContinue
            $env:GOWA_CMAKE_EXTRA = '-DCMAKE_SUPPRESS_REGENERATION=ON'
            try { Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba" } finally { Remove-Item Env:GOWA_CMAKE_EXTRA -ErrorAction SilentlyContinue }
        }
    }
    # report 814: o link parou em "undefined symbol" com o ninja só refazendo o link -- .obj de outra geração que
    # ficaram na pasta da build (as datas não denunciaram). Uma compilação do zero resolve; vale uma vez.
    if (-not (Test-Path $exe) -and (Novo-No-Log $l0 'undefined symbol')) {
        Msg 'o link encontrou partes de uma compilação anterior que não combinam: apagando a pasta da build e compilando do zero'
        Remove-Item -LiteralPath (Join-Path $R "port\$bd") -Recurse -Force -ErrorAction SilentlyContinue
        Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
    }
    # report 402: Visual Studio sem o Windows SDK (kernel32.lib); report 452: sem o "C++ CMake tools" (o cmake/ninja).
    # Pede ao instalador do VS o componente que falta e tenta de novo.
    $faltaSdk = -not (Test-Path $exe) -and (Select-String -LiteralPath $LOG -Pattern 'GOWA_ERRO_SDK' -SimpleMatch -Quiet)
    $faltaCmake = -not (Test-Path $exe) -and (Select-String -LiteralPath $LOG -Pattern 'GOWA_ERRO_CMAKE' -SimpleMatch -Quiet)
    if ($faltaSdk -or $faltaCmake) {
        $inst = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\setup.exe"
        if (Test-Path $inst) {
            $comp = if ($faltaSdk) { 'Microsoft.VisualStudio.Component.Windows11SDK.22621' } else { 'Microsoft.VisualStudio.Component.VC.CMake.Project' }
            Msg ("o Visual Studio está sem o {0}: instalando o componente (alguns minutos; o Windows pede permissão)" -f
                 $(if ($faltaSdk) { 'Windows SDK' } else { 'C++ CMake tools' }))
            Instalar-ComponenteVS $inst $comp
            if ($faltaSdk -and -not (Tem-SdkWindows)) {
                Msg ('o Windows SDK continua faltando. Abra o "Visual Studio Installer", clique em Modificar no Build Tools ' +
                     '2022 e marque "SDK do Windows 11" (em Componentes individuais); depois gere de novo')
            }
            Remove-Item -LiteralPath (Join-Path $R "port\$bd") -Recurse -Force -ErrorAction SilentlyContinue
            Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
        }
    }
    # report 1567 (03/12): Visual Studio sem as bibliotecas do MSVC (msvcrtd.lib, oldnames.lib; o build_portatil.cmd
    # confere o msvcrt.lib antes de configurar). Pede o componente ao instalador e tenta de novo; a pasta da build fica
    # (a falha vem antes do CMake). Se continuar faltando, a mensagem de Modificar no Build Tools.
    $semMsvc = $false
    if (-not (Test-Path $exe) -and (Novo-No-Log $l0 'GOWA_ERRO_MSVC')) {
        $inst = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\setup.exe"
        if ($env:GOWA_TESTE_SEM_MSVC -eq '1') { Msg 'teste: o instalador do Visual Studio não é chamado (GOWA_TESTE_SEM_MSVC)' }
        elseif ((Test-Path $inst) -and -not $script:pediuMsvc) {
            $script:pediuMsvc = $true   # a portátil depois da nativa não pede de novo
            Msg 'o Visual Studio está sem as bibliotecas do C++ (MSVC): instalando o componente (alguns minutos; o Windows pede permissão)'
            Instalar-ComponenteVS $inst 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
        }
        $l2 = (Get-Item -LiteralPath $LOG).Length
        Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
        $semMsvc = -not (Test-Path $exe) -and (Novo-No-Log $l2 'GOWA_ERRO_MSVC')
        if ($semMsvc) {
            Msg ('as bibliotecas do C++ continuam faltando. Abra o "Visual Studio Installer", clique em Modificar no Build Tools ' +
                 '2022 e marque "Desenvolvimento para desktop com C++" (com o MSVC v143 e o SDK do Windows 11); depois gere de novo')
        }
    }
    # report 415: o ninja parou no meio dos arquivos grandes da PPU (provável falta de memória com muitos clang em
    # paralelo). A compilação continua de onde parou com 2 de cada vez. Sem as bibliotecas do MSVC não adianta (a
    # mensagem acima já diz o que fazer).
    if (-not (Test-Path $exe) -and -not $semMsvc -and (Test-Path (Join-Path $R "port\$bd\build.ninja"))) {
        Msg 'a compilação parou; tentando de novo com 2 arquivos por vez (menos memória)'
        $env:GOWA_JOBS = '2'
        Exec $LOG "`"$R\scripts\build_portatil.cmd`" $ba"
    }
    if (Test-Path $exe) { Remove-Item -LiteralPath $ant -Force -ErrorAction SilentlyContinue; Anotar-Fontes $bd; return $true }
    if (Test-Path $ant) { Move-Item -LiteralPath $ant -Destination $exe -Force }
    return $false
}
# 16/11: uma atualização que só muda os fontes do port (port\*.cpp/.c/.h, port\edge, CMakeLists), com a mesma engine,
# não refazia a compilação: a etapa estava marcada como feita e o jogo seguia com o exe antigo. Os fontes são comparados
# com os anotados na última compilação (fontes_md5.txt da pasta da build); mudou algum, compila de novo (só o que mudou).
if ((Test-Path (Join-Path $OUT '6_compilar.ok')) -and -not $Refazer) {
    $arqFontes = Join-Path $R "port\$bdir\fontes_md5.txt"
    if (Test-Path $arqFontes) {
        $anotF = @{}
        foreach ($l in [IO.File]::ReadAllLines($arqFontes)) { if ($l -match '^([0-9A-F]{32}) (.+)$') { $anotF[$matches[2]] = $matches[1] } }
        $md5F = [Security.Cryptography.MD5]::Create(); $mudF = 0
        try {
            foreach ($f in (Fontes-Repo)) {
                $rel = $f.FullName.Substring($R.Length).TrimStart('\')
                if ($rel -notmatch '^port\\' -or $rel -notmatch '(\.(cpp|c|h)|CMakeLists\.txt)$') { continue }
                try { if ($anotF[$rel] -ne [BitConverter]::ToString($md5F.ComputeHash([IO.File]::ReadAllBytes($f.FullName))).Replace('-', '')) { $mudF++ } } catch { }
            }
        } finally { $md5F.Dispose() }
        if ($mudF -gt 0) {
            Msg "$mudF arquivo(s) do port mudaram desde a última compilação: compilando de novo"
            Remove-Item -LiteralPath (Join-Path $OUT '6_compilar.ok'), (Join-Path $OUT '7_jogar.ok') -Force -ErrorAction SilentlyContinue
        }
    }
}
# ---------------------------------------------------------------------------- ícone do jogo no exe
# 17/11: o gowa.exe saía sem ícone (o genérico do Windows no Explorer, no atalho e, fora do renderizador ao vivo, na
# barra de tarefas). A arte é do jogo: não vai no pacote. O ICON0.PNG da cópia do jogador (320x176) vira aqui o
# port\app.ico (quadrado, com faixas transparentes; 256 em PNG e 64/48/32/24/16 em 32 bits) e o port\app.rc que o
# CMakeLists do port já inclui quando existe. Os dois só são regravados quando mudam (a compilação não se refaz à
# toa). Qualquer falha aqui deixa o exe sem ícone, como antes, e a geração segue.
function Gerar-Icone {
    $rc = Join-Path $R 'port\app.rc'; $ico = Join-Path $R 'port\app.ico'
    $tinha = Test-Path -LiteralPath $rc -PathType Leaf
    # o CMakeLists só olha se o app.rc existe quando configura: quando ele aparece (ou some), a pasta de build que já
    # existe é configurada de novo (sem o build.ninja o build_portatil.cmd configura; os .obj ficam)
    $reconfigura = {
        foreach ($b in @('build_native', 'build_v3rz', 'build_x86-64-v2rz')) {
            Remove-Item -LiteralPath (Join-Path $R "port\$b\build.ninja") -Force -ErrorAction SilentlyContinue
        }
    }
    try {
        $png = $null
        foreach ($c in @((Join-Path (Pasta-Do-Disco (Join-Path $R 'vfs\PS3_GAME')) 'ICON0.PNG'), (Join-Path $R 'vfs\PS3_GAME\ICON0.PNG'))) {
            if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { $png = $c; break }
        }
        if (-not $png) { throw 'o disco não tem PS3_GAME\ICON0.PNG' }
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $bytes = [IO.File]::ReadAllBytes($png)
        $msOrig = New-Object IO.MemoryStream (, $bytes)
        $orig = [Drawing.Image]::FromStream($msOrig)
        $partes = New-Object Collections.Generic.List[object]
        try {
            foreach ($t in @(256, 64, 48, 32, 24, 16)) {
                $bmp = New-Object Drawing.Bitmap $t, $t, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
                try {
                    $g = [Drawing.Graphics]::FromImage($bmp)
                    try {
                        $g.Clear([Drawing.Color]::Transparent)
                        $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                        $g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                        $esc = [Math]::Min($t / $orig.Width, $t / $orig.Height)
                        $w = [Math]::Max(1, [int][Math]::Round($orig.Width * $esc)); $h = [Math]::Max(1, [int][Math]::Round($orig.Height * $esc))
                        $g.DrawImage($orig, [int](($t - $w) / 2), [int](($t - $h) / 2), $w, $h)
                    } finally { $g.Dispose() }
                    if ($t -eq 256) {
                        $ms = New-Object IO.MemoryStream
                        try { $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $dados = $ms.ToArray() } finally { $ms.Dispose() }
                    } else {
                        $ret = New-Object Drawing.Rectangle 0, 0, $t, $t
                        $bd = $bmp.LockBits($ret, [Drawing.Imaging.ImageLockMode]::ReadOnly, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
                        try {
                            $px = New-Object byte[] ($t * $t * 4)
                            for ($y = 0; $y -lt $t; $y++) {   # de baixo para cima, como o DIB
                                [Runtime.InteropServices.Marshal]::Copy([IntPtr]($bd.Scan0.ToInt64() + [int64]$y * $bd.Stride), $px, ($t - 1 - $y) * $t * 4, $t * 4)
                            }
                        } finally { $bmp.UnlockBits($bd) }
                        $mascara = New-Object byte[] ([int]([Math]::Floor(($t + 31) / 32)) * 4 * $t)   # máscara AND zerada: vale o alfa
                        $ms = New-Object IO.MemoryStream
                        try {
                            $bw = New-Object IO.BinaryWriter $ms
                            $bw.Write([uint32]40); $bw.Write([int32]$t); $bw.Write([int32]($t * 2)); $bw.Write([uint16]1); $bw.Write([uint16]32)
                            $bw.Write([uint32]0); $bw.Write([uint32]($px.Length + $mascara.Length)); $bw.Write([int32]0); $bw.Write([int32]0)
                            $bw.Write([uint32]0); $bw.Write([uint32]0)
                            $bw.Write($px); $bw.Write($mascara); $bw.Flush()
                            $dados = $ms.ToArray()
                        } finally { $ms.Dispose() }
                    }
                    $partes.Add(@{ t = $t; d = $dados })
                } finally { $bmp.Dispose() }
            }
        } finally { $orig.Dispose(); $msOrig.Dispose() }
        $ms = New-Object IO.MemoryStream
        try {
            $bw = New-Object IO.BinaryWriter $ms
            $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$partes.Count)
            $pos = 6 + 16 * $partes.Count
            foreach ($q in $partes) {
                $lado = if ($q.t -ge 256) { 0 } else { $q.t }
                $bw.Write([byte]$lado); $bw.Write([byte]$lado); $bw.Write([byte]0); $bw.Write([byte]0)
                $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$q.d.Length); $bw.Write([uint32]$pos)
                $pos += $q.d.Length
            }
            foreach ($q in $partes) { $bw.Write([byte[]]$q.d) }
            $bw.Flush()
            $novo = $ms.ToArray()
        } finally { $ms.Dispose() }
        $igual = $false
        if (Test-Path -LiteralPath $ico -PathType Leaf) {
            $velho = [IO.File]::ReadAllBytes($ico)
            $igual = ($velho.Length -eq $novo.Length) -and ([Convert]::ToBase64String($velho) -eq [Convert]::ToBase64String($novo))
        }
        if (-not $igual) { [IO.File]::WriteAllBytes($ico, $novo) }
        $texto = "// gerado pelo gerar.ps1 a partir do ICON0.PNG do disco do jogador`r`n1 ICON `"app.ico`"`r`n"
        if (-not (Test-Path -LiteralPath $rc -PathType Leaf) -or ([IO.File]::ReadAllText($rc) -ne $texto)) {
            [IO.File]::WriteAllText($rc, $texto, (New-Object Text.ASCIIEncoding))
        }
        if (-not $tinha) { & $reconfigura }
        Msg "ícone do jogo: $png -> port\app.ico ($($novo.Length) bytes$(if ($igual) { ', igual ao de antes' }))"
    } catch {
        Msg "AVISO: o exe fica sem o ícone do jogo ($($_.Exception.Message))"
        Remove-Item -LiteralPath $rc, $ico -Force -ErrorAction SilentlyContinue
        if ($tinha) { & $reconfigura }
    }
}
# report 1399 (21/11): o clang de um Visual Studio 2022 antigo (anterior ao 19, avisa "unknown attribute 'preserve_none'")
# caía ("clang frontend command failed due to signal") num arquivo grande do código traduzido das SPUs, também com 2
# arquivos por vez. O jogo pede o clang 19 ou mais novo (o do VS 2022 17.13 em diante): mais antigo, o instalador do VS
# é chamado para atualizar o Build Tools (o Windows pede permissão); se continuar antigo, o gerador para e explica.
function Versao-Clang {
    $c = Join-Path $VS 'VC\Tools\Llvm\x64\bin\clang.exe'
    if (-not (Test-Path -LiteralPath $c)) { return 0 }
    $t = "$(@(SemExcecao { & $c --version 2>$null })[0])"
    if ($t -match 'clang version (\d+)\.') { return [int]$matches[1] }
    return 0
}
function Conferir-Clang {
    $v = Versao-Clang
    if ($v -eq 0 -or $v -ge 19) { return }
    $inst = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\setup.exe"
    if (Test-Path -LiteralPath $inst) {
        Msg "o clang do Visual Studio é a versão $v, e o jogo precisa da 19 ou mais nova: atualizando o Visual Studio Build Tools (alguns minutos; o Windows pede permissão)"
        $logVs = Join-Path $OUT 'vs_instala.log'
        $args_ = @('update', '--installPath', "`"$VS`"", '--passive', '--norestart')
        try {
            $p = Start-Process -FilePath $inst -ArgumentList $args_ -Verb RunAs -Wait -PassThru -ErrorAction Stop
            Anotar $logVs "$(Get-Date) setup.exe $($args_ -join ' '): código $($p.ExitCode)"
            $t0 = Get-Date
            while (((Get-Date) - $t0).TotalMinutes -lt 40) {
                $vivos = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                    $_.Name -in 'vs_installer.exe', 'vs_installershell.exe', 'vs_setup_bootstrapper.exe' -or
                    ($_.Name -eq 'setup.exe' -and (-not $_.ExecutablePath -or $_.ExecutablePath -like '*\Microsoft Visual Studio\Installer\*')) })
                if (-not $vivos.Count) { break }
                Start-Sleep -Seconds 5
            }
        } catch {
            Anotar $logVs "$(Get-Date) setup.exe $($args_ -join ' '): não abriu ($($_.Exception.Message))"
        }
        $v = Versao-Clang
        if ($v -ge 19) { Msg "clang do Visual Studio atualizado: versão $v"; return }
    }
    throw ("o clang do Visual Studio é a versão $v, antiga demais para compilar o jogo (ele cai nos arquivos grandes do código das SPUs). " +
           'Abra o "Visual Studio Installer" e clique em Atualizar no Build Tools 2022 (ou rode num terminal: winget upgrade -e --id ' +
           'Microsoft.VisualStudio.2022.BuildTools); depois gere de novo.')
}
Etapa '6_compilar' {
    Conferir-Clang
    Gerar-Icone   # 17/11: o ícone do jogo entra no exe (port\app.rc)
    # 12/11: a tabela de NIDs do HLE é do runtime da engine (não da tradução): refeita aqui, uma engine que só muda o
    # runtime recompila sem traduzir o PPU de novo
    Push-Location $ENG
    try { Exec $LOG "$ENGINE_BIN\ppu_nids.exe --all --out `"$R\port\recompiled\ppu_hle_nids.cpp`"" } finally { Pop-Location }
    $env:GOWA_VS = $VS
    $env:FFMPEG_DIR = Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME"
    # reports 398/402 (30/10): o build_portatil.cmd roda o vcvars64 com o PATH só do Windows; o Python volta por aqui
    # reports 470/473/474: sem Python escolhido ($py nulo) o Split-Path parava a etapa; o build_portatil.cmd usa então
    # o PATH do jogador, como antes do 932cbf8
    # o mesmo Python vai para o cmake (GOWA_PY_EXE), em vez do find_package(Python3) procurar outro por conta própria
    if ($py) { $env:GOWA_PY_DIR = Split-Path -Parent $py; $env:GOWA_PY_EXE = $py }
    else { Remove-Item Env:GOWA_PY_DIR, Env:GOWA_PY_EXE -ErrorAction SilentlyContinue }
    $ok = $false
    try { $ok = Compilar-Build $alvo } catch { if ($alvo -ne 'nativa') { throw }; Anotar $LOG "`r`n=== a nativa parou: $_" }
    if (-not $ok -and $alvo -eq 'nativa') {
        # a nativa não compilou: a portátil, com aviso (o jogo continua jogável)
        Msg 'AVISO: a build nativa não compilou; gerando a portátil (AVX2) no lugar'
        $script:alvo = 'portatil'; $script:bdir = Pasta-Build 'portatil'
        $script:motivo = "a nativa não compilou ($motivo); portátil no lugar"
        $ok = Compilar-Build 'portatil'
    }
    if (-not $ok) {
        # o launcher só manda o fim do log: as linhas de erro vão para o fim e para a mensagem
        $err = @(Select-String -LiteralPath $LOG -Pattern 'FAILED:|error:|fatal error|GOWA_ERRO_|LINK : |lld-link: error|reconhecido como|incorreta|CMake Error' |
                 Select-Object -First 30 | ForEach-Object { $_.Line.Substring(0, [Math]::Min(300, $_.Line.Length)) })
        Anotar $LOG ("`r`n=== erros da compilação (primeiras linhas)`r`n" + ($err -join "`r`n"))
        throw ("o gowa.exe não foi gerado (veja $LOG)" + $(if ($err) { "`r`n" + (($err | Select-Object -First 8) -join "`r`n") } else { '' }))
    }
}
# o launcher abre o primeiro exe que existir (build_native antes da build_v3rz): o exe da outra versão (de uma
# geração anterior, reports 461/462) fica renomeado, e o build.txt diz qual abrir
foreach ($o in @('build_native', 'build_v3rz', 'build_x86-64-v2rz')) {
    $velho = Join-Path $R "port\$o\gowa.exe"
    if ($o -ne $bdir -and (Test-Path $velho)) {
        Move-Item -LiteralPath $velho -Destination "$velho.antigo" -Force -ErrorAction SilentlyContinue
        Msg "a $o de antes ficou como gowa.exe.antigo (o jogo abre a $bdir)"
    }
}
$usada = Nome-Build $bdir
[IO.File]::WriteAllLines($infoBuild, [string[]]@("escolhida=$escolha", "usada=$usada", "pasta=$bdir", "exe=port/$bdir/gowa.exe", "motivo=$motivo"), (New-Object Text.UTF8Encoding $false))   # UTF-8 sem BOM
Msg "versão da build: escolhida $escolha, usada $usada ($motivo)"

# ---------------------------------------------------------------------------- jogar.cmd
# report 1074: a cópia das DLLs do FFmpeg parava com "avcodec-63.dll em uso por outro processo" (o gowa.exe de uma
# geração anterior aberto, ou o antivírus examinando o arquivo). As iguais às de lá ficam (gerar de novo com o jogo
# aberto não precisa trocar nada); as outras, com algumas tentativas, e no fim uma mensagem que diz o que segura o arquivo.
function Copiar-Dlls([string]$de, [string]$para) {
    foreach ($f in @(Get-ChildItem -Path $de -Filter *.dll -File)) {
        $alvo = Join-Path $para $f.Name
        $igual = $false
        try {
            $igual = (Test-Path -LiteralPath $alvo -PathType Leaf) -and (Get-Item -LiteralPath $alvo).Length -eq $f.Length -and
                     (Get-FileHash -LiteralPath $alvo -Algorithm SHA256 -ErrorAction Stop).Hash -eq (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
        } catch { }   # a de lá nem se lê (travada de vez): tenta copiar, e a mensagem do fim explica
        if ($igual) { continue }
        $ultimo = $null
        foreach ($t in 1..6) {
            try { Copy-Item -LiteralPath $f.FullName -Destination $alvo -Force -ErrorAction Stop; $ultimo = $null; break }
            catch { $ultimo = $_; Start-Sleep -Seconds 3 }
        }
        if ($ultimo) {
            $abertos = @(Get-Process -Name gowa -ErrorAction SilentlyContinue | Where-Object {
                try { $_.Path -and $_.Path.StartsWith($R, [StringComparison]::OrdinalIgnoreCase) } catch { $false } })
            $quem = if ($abertos) { "o jogo ainda está aberto (gowa.exe, processo $(($abertos | ForEach-Object Id) -join ', ')): feche o jogo" }
                    else { 'outro programa está usando o arquivo (em geral o antivírus examinando a DLL): espere um pouco ou libere a pasta do port no antivírus' }
            throw "não consegui copiar $($f.Name) para $para ($($ultimo.Exception.Message)). Provável causa: $quem, e gere de novo."
        }
    }
}
Etapa '7_jogar' {
    $b = Join-Path $R "port\$bdir"
    Copiar-Dlls (Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME\bin") $b
    $j = Join-Path $R 'jogar.cmd'
    Set-Content -Path $j -Encoding ASCII -Value @(
        '@echo off',
        'rem Gerado pelo gerar.ps1. Variaveis opcionais: GOWA_FLIP_HZ (0 = sem limitador), GOWA_RES_SCALE (1-4).',
        'setlocal',
        'set "RAIZ=%~dp0"',
        'set "PS3_VFS_ROOT=%RAIZ%vfs"',
        'set "PS3_LIBSRE_IMAGE=%RAIZ%fw\lle\libsre_image.bin"',
        'if not defined PS3_SAVE_ROOT set "PS3_SAVE_ROOT=%RAIZ%saves"',
        'if not exist "%PS3_SAVE_ROOT%" mkdir "%PS3_SAVE_ROOT%"',
        'if not exist "%RAIZ%out" mkdir "%RAIZ%out"',
        "if not exist `"%RAIZ%port\$bdir\avcodec-*.dll`" copy /y `"%RAIZ%dl\ffmpeg9\$FFMPEG_NOME\bin\*.dll`" `"%RAIZ%port\$bdir\`" >nul 2>&1",
        "cd /d `"%RAIZ%port\$bdir`"",
        'gowa.exe "%RAIZ%jogo\GOWA.elf" > "%RAIZ%out\jogo.log" 2>&1')
}
# report 1172 (13/11): tela preta nos vídeos (abertura e fundo do menu) porque as DLLs do FFmpeg tinham sumido da
# pasta do jogo ("avcodec-63.dll not found": antivírus, limpeza ou cópia de outra pasta), e a etapa 7_jogar, já
# marcada como feita, não as copiava de novo. Toda geração confere (as iguais ficam; só copia o que falta ou mudou).
if (Test-Path (Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME\bin\*.dll")) {
    Copiar-Dlls (Join-Path $R "dl\ffmpeg9\$FFMPEG_NOME\bin") (Join-Path $R "port\$bdir")
}
# ---------------------------------------------------------------------------- shaders pré-compilados
# Os shaders do jogo traduzidos e compilados (o DXBC, que serve a qualquer placa), juntados dos PCs de teste por
# scripts\pacote_shaders.py, vêm de um asset da release "shaders" do repositório: sem eles, cada shader novo
# custa ~40-75 ms na primeira vez que aparece e o jogo engasga ao entrar numa área nova. Vão para o cache do jogo
# (o GOWA_CACHE_DIR do launcher, <port>\cache) sem sobrescrever o que o PC do jogador já compilou; um shader que
# não esteja no pacote é compilado na hora, como antes. Roda a cada geração, baixa só quando o pacote mudou, e
# uma falha aqui não para nada. Primeiro o servidor do launcher (Cloudflare), depois a release do GitHub.
$SHADERS_URLS = @('https://otavix-launcher.otavix-launcher-servidor.workers.dev/v1/arquivos/shaders/otavix010/gow-ascension-pc',
                  'https://github.com/otavix010/gow-ascension-pc/releases/download/shaders')
function Instalar-Shaders([string]$SHADERS_URL) {
    $cache = Join-Path $R 'cache\rsx_shader_cache_v2'
    $marca = Join-Path $R 'cache\shaders_pacote.txt'
    $dl = Join-Path $R 'dl'
    New-Item -ItemType Directory -Force $cache, $dl | Out-Null
    $shaFile = Join-Path $dl 'shaders.zip.sha256'
    Baixar "$SHADERS_URL/shaders.zip.sha256" $shaFile
    $sha = ((Get-Content -LiteralPath $shaFile -Raw) -split '\s+')[0].Trim().ToLower()
    if ($sha -notmatch '^[0-9a-f]{64}$') { throw "o sha256 do pacote de shaders veio estranho" }
    if ((Test-Path -LiteralPath $marca) -and ((Get-Content -LiteralPath $marca -Raw).Trim() -eq $sha)) {
        Msg 'shaders pré-compilados: já estão no cache'
        return
    }
    $zip = Join-Path $dl 'shaders.zip'
    Msg 'baixando os shaders pré-compilados (o jogo engasga menos ao entrar em áreas novas)'
    Baixar "$SHADERS_URL/shaders.zip" $zip
    $got = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower()
    if ($got -ne $sha) { Remove-Item -LiteralPath $zip -Force; throw "o pacote de shaders chegou diferente do esperado" }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    $novos = 0
    try {
        foreach ($e in $z.Entries) {
            # só os arquivos de shader da pasta do pacote, pelo nome: nada fora do cache
            if ($e.FullName -notmatch '^rsx_shader_cache_v2/([VP]_[0-9a-f]{16}_[0-9a-f]{8}\.bin)$') { continue }
            $dest = Join-Path $cache $Matches[1]
            if (Test-Path -LiteralPath $dest) { continue }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest)
            $novos++
        }
    } finally { $z.Dispose() }
    Remove-Item -LiteralPath $zip -Force
    Set-Content -LiteralPath $marca -Value $sha -Encoding ASCII
    Msg "shaders pré-compilados: $novos novos no cache"
}
$falhas = @()
foreach ($u in $SHADERS_URLS) {
    try { Instalar-Shaders $u; $falhas = @(); break } catch { $falhas += $_.Exception.Message }
}
if ($falhas) { Msg "shaders pré-compilados não instalados ($($falhas -join '; ')); o jogo compila cada um na primeira vez" }

Msg "pronto. Para jogar: $R\jogar.cmd  (log em out\jogo.log)"
