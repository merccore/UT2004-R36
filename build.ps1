[CmdletBinding()]
param(
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'dist'),
    [ValidateRange(1,64)][int]$BuildJobs = 4,
    [string]$BuilderName = 'ut2004-r36h-builder'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Invoke-Docker {
    param([string[]]$DockerArgs)
    & docker @DockerArgs
    if ($LASTEXITCODE -ne 0) { throw "Docker falhou (exit code $LASTEXITCODE): docker $($DockerArgs -join ' ')" }
}

Write-Host '=== UT2004 R36H - cross-build AMD64 -> ARM64 / GLES v8 (memory-optimized) ===' -ForegroundColor Cyan

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker Desktop não encontrado/iniciado.' }
Invoke-Docker -DockerArgs @('version','--format','{{.Server.Version}}')
Invoke-Docker -DockerArgs @('buildx','version')

# O contexto do build é este fork; estes arquivos precisam estar na raiz.
foreach ($f in @('Dockerfile','patch_sdl.py','linux-arm64-toolchain.cmake')) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $f) -PathType Leaf)) { throw "Arquivo ausente: $f" }
}

$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $OutputDirectory) {
    if (@(Get-ChildItem -LiteralPath $OutputDirectory -Force).Count -gt 0) { throw "Pasta de saída não vazia: $OutputDirectory" }
} else { New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null }

try {
    Invoke-Docker -DockerArgs @('buildx','inspect',$BuilderName)
    Invoke-Docker -DockerArgs @('buildx','use',$BuilderName)
} catch {
    Write-Host "Criando builder Buildx '$BuilderName'..." -ForegroundColor Yellow
    Invoke-Docker -DockerArgs @('buildx','create','--name',$BuilderName,'--driver','docker-container','--use')
}
Invoke-Docker -DockerArgs @('buildx','inspect','--bootstrap')

$out = $OutputDirectory.Replace('\','/')
# O container é AMD64 nativo. O toolchain dentro dele gera executáveis AArch64.
# O código-fonte vem do contexto local (raiz deste fork), sem clonar de novo.
$buildArgs = @(
    'buildx','build','--platform','linux/amd64','--builder',$BuilderName,
    '--build-arg',"BUILD_JOBS=$BuildJobs",
    '--progress','plain','--output',"type=local,dest=$out",
    '--file',(Join-Path $PSScriptRoot 'Dockerfile'),$PSScriptRoot
)
Invoke-Docker -DockerArgs $buildArgs

$pkg = Join-Path $OutputDirectory 'UT2004'
$exe = Join-Path $pkg 'System/ut2004-bin'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Executável não encontrado após build.' }
Write-Host "BUILD CONCLUÍDO: $pkg" -ForegroundColor Green
Write-Host 'Atenção: o container foi compilado em AMD64, mas os executáveis gerados são ARM64.' -ForegroundColor Cyan
Write-Host 'Copie a pasta UT2004 para /roms2/ports/. Teste Onslaught (ex.: ONS-Torlan) e compare o uso de RAM nos logs.'
