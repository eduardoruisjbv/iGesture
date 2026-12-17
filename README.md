# iGesture

Controle o Mac com uma mão, pela câmera. macOS 14+, Apple Silicon, SwiftUI, AVFoundation e Apple Vision. Sem rede, áudio ou dependências externas.

## Instalar

Clique duas vezes em **Instalar iGesture.command**. Ele testa a lógica, compila e instala o app em `~/Applications/iGesture.app`. Precisa do Xcode. Depois disso, abra o iGesture como qualquer outro app.

## Testar

1. **Iniciar câmera** e autorizar o acesso.
2. Mostrar a **palma aberta e parada** por meio segundo. O ponteiro virtual fica amarelo.
3. **Começar teste de alvos**: 12 alvos, com erros e tempo médio no final.
4. Só se a prévia estiver confiável, **Ligar controle do Mac** e autorizar Acessibilidade. Depois, mostrar a palma de novo.

**Esc** pausa na hora. A mão na barra de menus mostra o estado e também pausa.

## Gestos

| Gesto | Resultado |
| --- | --- |
| Palma aberta e parada por 0,6 s | Liga ou desliga |
| Indicador esticado e mão em movimento | Move o ponteiro |
| Indicador dobrado ou punho | Para o ponteiro, para reposicionar a mão |
| Pinça polegar e indicador | Pressiona, e abrir solta. Duas rápidas fazem clique duplo |
| Pinça mantida e mão em movimento | Arrasta, inclusive entre monitores |
| Pinça polegar e médio, com o médio esticado | Clique direito |
| Indicador e médio juntos e esticados | Rola, na direção configurada no macOS |

O movimento é relativo, como num trackpad. O ponteiro segue os nós dos dedos, não a ponta, para não escorregar durante a pinça.

## Segurança

- O controle do Mac começa desligado, nunca é salvo e depende de Acessibilidade.
- Mão perdida por 0,2 s: solta o botão. Por 1,5 s: desliga os gestos, e é preciso mostrar a palma de novo. O controle do Mac continua autorizado até Esc, pausa ou parar a câmera.
- Câmera travada por 0,35 s: solta o botão e desliga os gestos.

## Gravações

**Gravar pontos da mão** salva coordenadas, gestos e atraso, nunca imagem, em `~/Library/Application Support/iGesture`. O resultado de cada teste de alvos concluído também fica ali.

Para repassar uma gravação pelo motor atual, depois de rodar o teste uma vez:

```sh
DerivedData/GestureCheck "$HOME/Library/Application Support/iGesture/gravacao_DATA.jsonl"
```

## Pendente

Os limiares foram testados só com uma mão sintética. Precisão, conforto e atraso dependem de teste físico.
