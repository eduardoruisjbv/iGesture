# iGesture

Controle o Mac com as mãos, pela câmera. macOS 14+, Apple Silicon, SwiftUI, AVFoundation e Apple Vision. Sem rede, áudio ou dependências externas.

## Instalar

Clique duas vezes em **Instalar iGesture.command**. Ele testa a lógica, compila e instala o app em `~/Applications/iGesture.app`. Precisa do Xcode. Depois disso, abra o iGesture como qualquer outro app.

## Usar

1. Na barra de menus, clique na mão e em **Ligar iGesture**. Na primeira vez, autorize câmera e Acessibilidade.
2. Mostre a **palma aberta e parada** por meio segundo. O círculo translúcido aparece.
3. **Esc** pausa na hora.

O círculo é o cursor do iGesture. O do mouse continua o original: o macOS tem um ponteiro só, então ele é levado até o círculo no instante do clique, do arrasto ou da rolagem, e volta para onde estava.

Em **Janela de testes e ajustes** ficam a prévia, as câmeras, o teste de alvos e a gravação. Com ela fechada, o app não gera imagem, sai do Dock e gasta menos.

## Gestos

| Gesto | Resultado |
| --- | --- |
| Palma aberta e parada por 0,6 s | Liga ou desliga |
| Dois dedos apontando, juntos ou em V, em qualquer direção | Move o cursor |
| Punho fechado | Para o cursor, para reposicionar a mão |
| Pinça polegar e indicador | Pressiona, e abrir solta. Duas rápidas fazem clique duplo |
| Pinça mantida e mão em movimento | Arrasta, inclusive entre monitores |
| Pinça polegar e médio, ou pinça rápida da outra mão | Clique direito |
| Três dedos, ou pinça da outra mão em movimento | Rola, na direção configurada no macOS |

Qualquer mão pode comandar. Se a outra apontar enquanto a atual descansa, ela assume o cursor.

## Câmeras

Marque uma ou mais. A que vê melhor a mão comanda, e as outras só vigiam em ritmo lento. Como o movimento é relativo, a troca não faz o cursor saltar. Todas devem estar de frente para você.

O iPhone aparece pela Câmera de Continuidade. O iPad não é oferecido pela Apple como câmera para Mac, e dependeria de um app próprio.

## Segurança

- O controle do Mac começa desligado, nunca é salvo e depende de Acessibilidade.
- Mão perdida por 0,2 s: solta o botão. Por 1,5 s: desliga os gestos, e é preciso mostrar a palma de novo. O controle continua autorizado até Esc ou Desligar.
- Mão parada por 10 s: desliga os gestos. Mão cortada pela borda ou mal vista não inicia nada.
- Câmera travada por 0,5 s: solta o botão e desliga os gestos.

## Gravações

**Gravar pontos da mão** salva coordenadas, gestos e atraso, nunca imagem, em `~/Library/Application Support/iGesture`. O resultado de cada teste de alvos concluído também fica ali.

Para repassar uma gravação pelo motor atual, depois de rodar o teste uma vez:

```sh
"$HOME/Library/Caches/iGesture-build/GestureCheck" "$HOME/Library/Application Support/iGesture/gravacao_DATA.jsonl"
```

## Pendente

Os limiares foram testados só com uma mão sintética. Precisão, conforto e atraso dependem de teste físico.
