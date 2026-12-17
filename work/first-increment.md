## iGesture — primeira versão implementada

**Build concluído com sucesso** para macOS 14+, Apple Silicon, usando Xcode 27.3.

- Prévia espelhada da câmera com rastreamento da mão pelo Apple Vision.
- Visualização dos pontos e articulações.
- Controles Iniciar, Parar e Esc.
- Permissão solicitada somente após iniciar.
- Processamento local, sem gravação, áudio, rede ou controle global do cursor.

### Equipe acionada

| Especialidade | Modelo atribuído |
|---|---|
| Engenharia macOS | `gpt-6.2-sol` |
| Visão computacional | `gpt-6.2-astra` |
| Interface | `gpt-6.1-terra` |
| QA e privacidade | `gpt-6.3-astra` |

A revisão identificou um problema potencial no encerramento da câmera. Corrigi a implementação e recompilei com sucesso.

### Arquivos criados

- `iGesture.xcodeproj/project.pbxproj`
- `iGesture/iGestureApp.swift`
- `iGesture/CameraService.swift`
- `iGesture/ContentView.swift`
- `iGesture/Info.plist`
- `iGesture/iGesture.entitlements`

[Projeto Xcode](./iGesture.xcodeproj) · [Aplicativo compilado](./DerivedData/Build/Products/Debug/iGesture.app)

**Validação pendente:** enquadramento da webcam interna, precisão, latência e encerramento físico da captura.

Não executei o aplicativo, solicitei acesso à câmera, adicionei ou rodei testes, nem fiz commit ou push.