# UT2004-R36 — Unreal Tournament 2004 para consoles RK3326

[English](README.md) | **Português (Brasil)**

Port do **Unreal Tournament 2004** (build 3369, projeto *Modernized* de
[K-Adam](https://github.com/K-Adam/UT2004)) para consoles portáteis Linux
ARM64 com **RK3326 + GPU Mali-G31**, como **R36H** e **R36S**, rodando
**SDL3/KMSDRM + OpenGL ES** diretamente no driver Mali do firmware
(dArkOSen e derivados) — sem X11, Wayland ou Vulkan.

> Este repositório é um fork focado nesses consoles. Para as plataformas
> originais (Windows, Linux desktop, macOS, Android, web), use o projeto
> [upstream](https://github.com/K-Adam/UT2004).

## Hardware alvo

| Item | Especificação |
|---|---|
| SoC | Rockchip RK3326 (4× Cortex-A35) |
| GPU | Mali-G31, OpenGL ES 3.2 |
| RAM | ~1 GB compartilhada (≈895 MB utilizáveis pelo sistema) |
| Tela | 640×480 |
| Vídeo/som | KMS/DRM + OpenAL (driver do firmware) |

**O conteúdo do jogo não está neste repositório nem no build.** É preciso
uma instalação retail do UT2004 **build 3369** (a última versão oficial,
patch 3369) já presente no console (mapas, texturas, sons, músicas etc.) —
o build produz apenas os binários e scripts, e foi feito para os arquivos
originais dessa versão. Veja "Como instalar no console" abaixo antes de
copiar qualquer coisa.

## O que funciona

- Menu, modos de jogo clássicos e **Onslaught** (o modo que antes morria
  por falta de memória ao carregar mapas como ONS-Torlan).
- Cross-compile AMD64 → ARM64 via Docker, sem emulação ARM no PC.

## Por que este fork existe (mudanças em relação ao upstream)

O problema central era **memória**: o Mali-G31 não expõe compressão DXT,
então o renderer descomprimia cada textura DXT e a armazenava como RGBA8
permanente (**4 bytes/pixel** na GPU — memória não liberável pelo kernel).
Nos mapas Onslaught isso esgotava os ~900 MB e o OOM-killer fechava o jogo
(exit 137) durante o precaching de texturas. Além disso, o limite de
tamanho de textura reportado pela GPU (8192) fazia o engine subir texturas
no maior mip mesmo numa tela 640×480.

Correções aplicadas nos fontes (não em patches de build, exceto o SDL):

1. **Transcodificação de texturas sem DXT** (`OpenGLDrv/Src/OpenGLResource.cpp`):
   - DXT1 opaco → **ETC2 RGB** (`GL_COMPRESSED_RGB8_ETC2`, nativo do
     Mali-G31 em GLES3): 0,5 byte/pixel — 8× menos que RGBA8.
   - DXT1 com alpha 1-bit, DXT3 e DXT5 → **RGBA4** (2 bytes/pixel).
   - Demais formatos seguem o caminho upstream.
2. **Teto de tamanho de textura** (`OpenGLRenderDevice.cpp`):
   `MaxTextureSize` limitado a 512 por padrão (mips maiores são descartados
   no upload). Num 1024×1024, a economia combinada chega a ~32×.
3. **Recuperação de contexto EGL stale** (`OpenGLRenderDevice.cpp`): se o
   cache interno do SDL diz que o contexto está atual mas
   `eglGetCurrentContext()` retorna NULL (causa de uma antiga tela preta),
   o `Lock()` faz unbind/rebind real. Silencioso, sem log por frame.
4. **Fallback de MSAA**: se o FBO multisample estiver incompleto no driver,
   ele é descartado e o jogo renderiza no FBO simples (sem tela preta).
5. **SDL3**: no fallback de inicialização EGL ES3→ES2 do KMSDRM, limpar a
   biblioteca EGL meio-inicializada antes de tentar de novo
   (`patch_sdl.py`, aplicado pelo `Dockerfile` na cópia local do SDL).
6. **Layout do pacote**: `System/Default.ini` usa `Paths=../Scripts/*.u`
   (os scripts ficam em `UT2004/Scripts`, ao lado de `System/`), e o
   target `ucc_make` do CMake só é definido quando existe o alvo `UCC`
   (binário cruzado não executa no host de build).

Licença: a mesma do upstream, **MPL-2.0** (ver `LICENSE`).

## Como compilar

Pré-requisitos no PC de build:

- **Docker** (Docker Desktop no Windows, sempre com containers Linux;
  não é preciso nenhuma emulação ARM64) ou Docker Engine no Linux.
- Git (e, no Windows, PowerShell; no Linux/macOS/WSL/Git Bash, bash).

Na primeira vez, inicialize o submódulo (o resto da árvore vem junto):

```sh
git submodule update --init
```

(Se você esquecer, o `Dockerfile` clona o `metoolkit-karma` na revisão
fixada do superprojeto automaticamente.)

### Windows (PowerShell)

```powershell
.\build.ps1
# parâmetros úteis:
.\build.ps1 -BuildJobs 8
.\build.ps1 -OutputDirectory C:\temp\ut2004-build
```

### Linux / macOS / WSL / Git Bash

```sh
./build.sh
# parâmetros úteis:
./build.sh /caminho/para/a/saida
BUILD_JOBS=8 ./build.sh
```

O que acontece: um container AMD64 monta um sysroot ARM64, compila o SDL3
(KMSDRM + OpenGL ES, sem X11/Wayland/Vulkan) e depois este fork já com as
correções acima, via toolchain cruzado (`linux-arm64-toolchain.cmake`).
O resultado sai em **`./dist/UT2004/`**:

| Pasta/arquivo em `dist/UT2004/` | Conteúdo |
|---|---|
| `System/` | Binários AArch64 (`ut2004-bin`, módulos `.so`), `libSDL3` em `System/lib/` e os `.ini` |
| `Scripts/` | Pacotes de script compilados (`.u`) |
| `Help/`, `Web/`, `KarmaData/`, `Foliage/`, `HDTextures/` | Dados auxiliares do jogo |
| `UT2004-R36H.sh` | Launcher (define `LD_LIBRARY_PATH`, driver KMSDRM e as variáveis R36H) |
| `BUILD-R36H-GL-DIAG.txt` | Versão e resumo do build |

O primeiro build leva ~10–20 minutos; os seguintes reaproveitam o cache
do Docker. A pasta de saída precisa estar vazia (apague `dist/` ou passe
outra pasta como argumento).

## Como instalar no console (copiar certo)

> ⚠️ **Não substitua a pasta do jogo inteira.** O build **não** contém os
> dados do jogo (mapas, texturas, sons, músicas, meshes…). A forma certa
> é **sobrepor** (`dist/UT2004/` → `/roms2/ports/UT2004/`), preservando o
> que já existe. Os arquivos originais do jogo devem ser da **build 3369**
> (possivelmente com outros idiomas sobrepostos, desde que a base seja a
> 3369); misturar arquivos de outras builds pode quebrar pacotes de script
> e referências de GUID/versão.

1. **Faça backup** da pasta atual do jogo no console
   (`/roms2/ports/UT2004`), em especial `System/UT2004.ini` e
   `System/User.ini` (suas configurações e configs de controles salvam).
2. Copie **por cima** (merge) o conteúdo de `dist/UT2004/` para
   `/roms2/ports/UT2004/`. Se o explorador de arquivos perguntar, escolha
   mesclar/sobrescrever — nunca "substituir a pasta".
   Pastas que **não** vêm do build e devem continuar intactas: `Maps`,
   `Textures`, `Sounds`, `Music`, `Animations`, `StaticMeshes`, `Speech`,
   `Save`.
3. Se a cópia sobrescrever `System/UT2004.ini`/`User.ini`, restaure as
   cópias do backup. O **`System/Default.ini` deve ficar o do build**
   (é ele que aponta para `../Scripts`).
4. Se a sua porta usa um launcher próprio (ex.: PortMaster), você pode
   mantê-lo: basta acrescentar a ele as duas linhas de ambiente do
   `UT2004-R36H.sh` do pacote (ou simplesmente usar o launcher do pacote).
5. Cópias feitas pelo Windows (SMB/cartão) perdem o bit de execução.
   No console, uma única vez (SSH ou terminal):

   ```sh
   cd /roms2/ports/UT2004
   chmod +x UT2004-R36H.sh System/ut2004-bin System/ucc-bin 2>/dev/null
   find System -maxdepth 2 -name '*.so*' -exec chmod +x {} +
   ```

6. Inicie o jogo pelo atalho da porta, como antes.

## Configuração (variáveis de ambiente)

Definidas com valores padrão no launcher; o ambiente tem prioridade,
então editar o `UT2004-R36H.sh` já ajusta sem recompilar:

| Variável | Padrão | Efeito |
|---|---|---|
| `R36H_MAX_TEXTURE_SIZE` | `512` | Maior mip de textura enviado à GPU. `1024` = mais nitidez e mais RAM; `256` = mais economia em mapas grandes; `0` = sem teto (limite do Mali). |
| `R36H_TEXTURE_MODE` | `etc2` | `etc2` = ETC2 p/ DXT1 opaco + RGBA4 p/ alpha; `lowbpp` = RGB565/RGBA4 p/ tudo; `rgba8` = legado (consome ~8× mais RAM, só para comparação/debug). |

Os gráficos dentro do jogo (escala de resolução, efeitos) detectam o
Mali-G31 como GPU fraca na primeira execução e já nascem reduzidos —
não é preciso mexer nas opções para o primeiro teste.

## Testando e acompanhando

- Vá direto a um mapa **Onslaught** (ex.: ONS-Torlan). O carregamento é
  **mais lento que no PC** (a transcodificação ETC2 roda na CPU do
  RK3326) — isso é esperado; mapas grandes podem levar minutos.
- No log do jogo (`System/UT2004.log` / log do launcher), deve aparecer
  `max texture 512` e `R36H texture mode 2`. Se aparecer `mode 0`, o
  launcher não está exportando `R36H_TEXTURE_MODE=etc2`.
- Compare o uso de memória entre partidas olhando o log do sistema /
  diagnóstico do launcher: com a v8 o pico em Torlan fica bem abaixo
  dos ~800 MB que causavam o OOM na versão anterior.

## Problemas comuns

- **Fecha sozinho ao carregar um mapa (exit 137/OOM):** confirme
  `R36H_TEXTURE_MODE=etc2`, feche outros apps abertos e, se persistir num
  mapa muito grande, baixe `R36H_MAX_TEXTURE_SIZE=256`.
- **Tela preta ao abrir:** confira se `System/OpenGLDrv.so` é o do build
  novo (a recovery de EGL vazada para `Lock()` loga no máximo
  `stale EGL context recovery` algumas vezes). Reinstale sobrepondo o
  pacote e verifique as permissões do passo 5 acima.
- **Texturas muito borradas:** suba `R36H_MAX_TEXTURE_SIZE=1024`
  (custa RAM). `lowbpp` é menos nítido que `etc2` em superfícies lisas.
- **`Pasta de saída não vazia`:** apague `dist/` ou passe outra pasta
  (`-OutputDirectory` / argumento do `build.sh`).
- **Docker não responde:** abra o Docker Desktop e espere o engine ficar
  pronto; no Windows, use containers Linux (não habilite emulação ARM64).
- **Erros `dlerror: ... alcReopenDeviceSOFT`** no log: inofensivos
  (símbolos de OpenAL mais novo que o do firmware); o áudio funciona.

## Estrutura (arquivos desta porta)

Na raiz do fork:

```
Dockerfile                    build completo (sysroot ARM64 + SDL3 + este fork)
build.sh / build.ps1          atalhos de build (saída padrão: ./dist)
linux-arm64-toolchain.cmake   toolchain de cross-compile AMD64 → AArch64
patch_sdl.py                  patch mínimo do SDL3 (fallback EGL ES3→ES2)
.dockerignore                 mantém .git e ./dist fora do contexto
```

Fontes alterados em relação ao upstream: `OpenGLDrv/Src/OpenGLResource.cpp`,
`OpenGLDrv/Src/OpenGLRenderDevice.cpp`, `CMakeLists.txt` (guarda do
`ucc_make`) e `System/Default.ini` (paths do pacote).

## Créditos

- [UT2004 Modernized](https://github.com/K-Adam/UT2004) (K-Adam e
  colaboradores) — o port em si, SDL3, OpenGL ES, Bullet/Karma.
- [SDL3](https://github.com/libsdl-org/SDL) — libsdl-org.
- Projeto sem afiliação com a Epic Games; conteúdo do jogo não incluído.
