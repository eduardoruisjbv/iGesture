MVP implementado no [iGesture](./iGesture) com três subagentes reais, responsáveis por gestos, integração macOS e interface.

| Funcionalidade | Estado |
|---|---|
| Cursor pelo indicador | Implementado |
| Pinça rápida para clique esquerdo | Implementado |
| Pinça mantida para arrastar | Implementado |
| Pinça com o médio para clique direito | Implementado |
| Rolagem com dois dedos | Implementado |
| Prévia local e pausa com Esc | Implementado |
| Controle global opcional | Implementado |

**Build macOS arm64 aprovado no Xcode 27.3.** A autoverificação sintética dos gestos também passou.

### Como executar

No Terminal, dentro da pasta `iGesture`:

```bash
open DerivedData/Build/Products/Debug/iGesture.app
```

1. Clique em **Iniciar câmera**.
2. Experimente os gestos na prévia local.
3. Se estiverem confiáveis, autorize Acessibilidade nos Ajustes do Sistema.
4. Clique em **Testei a prévia · Ativar controle do Mac**.
5. Pressione **Esc** para pausar.

O controle global começa desligado. A perda da mão desativa o controle e aciona a liberação de qualquer arrasto. Removi o App Sandbox deste build local para permitir a integração com Acessibilidade.

[README atualizado](./README.md) · [Autoverificação](./Checks/GestureCheck.swift)

**Validação pendente:** não abri o aplicativo nem concedi permissões. Precisão, latência, conforto e liberação efetiva do mouse ainda precisam de teste físico.