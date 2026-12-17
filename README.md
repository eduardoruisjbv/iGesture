# iGesture

MVP para macOS 14+ com SwiftUI, AVFoundation, Vision e Core Graphics. Uma mão, câmera integrada de preferência e tela principal. Processamento local, sem gravação, áudio, rede ou dependências externas. A câmera inicia desligada e o controle global nunca é salvo.

## Executar no Mac com Apple Silicon e Xcode

```sh
cd iGesture
xcodebuild -project iGesture.xcodeproj -scheme iGesture -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/DerivedData" build && open "$PWD/DerivedData/Build/Products/Debug/iGesture.app"
```

1. Clique em **Iniciar câmera**. O macOS pode pedir acesso à câmera. Mostre a mão inteira com o polegar afastado dos dedos.
2. Teste na **Prévia local**. O círculo amarelo mostra a posição e a linha abaixo da imagem indica o gesto. Cliques, arrasto e rolagem são simulados pelo indicador e pelo texto, sem eventos do sistema. Teste também **Esc** e **Retomar prévia**.
3. Só se o rastreamento e a pausa estiverem confiáveis, habilite o app em **Ajustes do Sistema → Privacidade e Segurança → Acessibilidade**. Se necessário, use **+** e **⌘⇧G** para localizar `iGesture/DerivedData/Build/Products/Debug/iGesture.app`. Uma recompilação com assinatura local pode exigir nova autorização.
4. Com a mão visível, clique em **Testei a prévia · Ativar controle do Mac**. O indicador fica laranja. Comece com os dedos separados. Se a permissão faltar, o app permanece na prévia. Esta versão local roda sem App Sandbox para usar [Acessibilidade](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox).
5. **Esc** ou **Pausar** suspende os gestos e mantém a câmera ligada. **Retomar prévia** volta ao modo local. **Parar câmera**, ocultar, minimizar ou fechar a janela encerra a captura.

## Gestos

| Movimento | Resultado |
| --- | --- |
| Apontar com o indicador | Mover o ponteiro |
| Pinçar polegar e indicador e soltar antes de 350 ms | Clique esquerdo |
| Manter a pinça por 350 ms e mover | Arrastar até soltar |
| Pinçar polegar e médio | Clique direito uma vez por pinça |
| Estender indicador e médio juntos e mover para cima ou baixo | Rolar com o ponteiro fixo. Separe os dedos para sair |

Ao pausar, perder os pontos necessários ou interromper a captura, o app envia a soltura de um arrasto ativo e desliga o controle global. Se os quadros pararem, há um temporizador de 350 ms. Para voltar a controlar o Mac é preciso ativar novamente. Enquanto o controle global está ativo, o app observa Esc em segundo plano sem registrar teclas. O macOS pode bloquear a soltura se a autorização já tiver sido revogada.

## Autoverificação sintética

Na raiz do projeto, sem abrir a câmera ou emitir eventos, execute

```sh
mkdir -p DerivedData && xcrun swiftc -module-cache-path "$PWD/DerivedData/ModuleCache.noindex" iGesture/HandLandmark.swift iGesture/GestureEngine.swift Checks/GestureCheck.swift -o DerivedData/GestureCheck && DerivedData/GestureCheck && echo CHECK_OK
```

O teste cobre pinças, arrasto, perda da mão, retomada e rolagem. Limiares, precisão, conforto, Esc em segundo plano e entrega dos eventos ainda precisam de validação física.
