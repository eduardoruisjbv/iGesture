# iGesture

Controle o Mac com as mãos, pela câmera. macOS 15+, Apple Silicon, SwiftUI, AVFoundation e Apple Vision. Sem rede, áudio ou dependências externas.

## Instalar

Precisa do Xcode. No Terminal, baixe o projeto e rode o instalador:

```sh
git clone https://github.com/eduardoruisjbv/iGesture.git
cd iGesture
./"Instalar iGesture.command"
```

Com o projeto já baixado, também dá para clicar duas vezes em **Instalar iGesture.command**. Ele testa a lógica, compila e instala o app em `~/Applications/iGesture.app`. Depois disso, abra o iGesture como qualquer outro app.

## Usar

Na primeira abertura, o app guia as duas permissões. Depois ele fica só na barra de menus: ligue o iGesture, mostre a palma aberta e use. **Esc** solta tudo na hora, e a palma retoma.

O círculo é o cursor do iGesture. O do mouse continua o original: o macOS tem um ponteiro só, então ele é levado até o círculo no instante do clique, do arrasto ou da rolagem, e volta para onde estava. O círculo se encaixa em botões, links, listas e sliders. Sobre texto vira uma barra fina, e a seleção segue a linha.

## Janela de desenvolvimento

```sh
open igesture://dev
```

Tem prévia da câmera, números, teste de alvos, gravação e **Medir desempenho**, que compara CPU, GPU e Neural Engine e guarda o melhor. Também existem `igesture://tutorial`, `igesture://ajustes` e `igesture://boas-vindas`.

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
| As duas mãos em pinça, afastando ou aproximando | Zoom (⌘+ e ⌘−) no app da frente |
| Polegar e mínimo esticados, como um telefone | Chama a Siri |
| Duas palmas abertas por um instante | Mostra a mesa. Repetir traz as janelas |

Qualquer mão pode comandar. Se a outra apontar enquanto a atual descansa, ela assume o cursor.

## Câmeras

Marque uma ou mais. A que vê melhor a mão comanda, e as outras só vigiam em ritmo lento. Como o movimento é relativo, a troca não faz o cursor saltar. Todas devem estar de frente para você.

O iPhone aparece pela Câmera de Continuidade. O iPad não é oferecido pela Apple como câmera para Mac, e dependeria de um app próprio.

## Siri, Spotlight e Atalhos

"Ligar o iGesture", "Desligar o iGesture", "Mostrar a mesa com iGesture", "Abrir o tutorial do iGesture" e "Ajustar a velocidade do iGesture". As mesmas ações aparecem no app Atalhos.

## Segurança

- O controle do Mac começa desligado, nunca é salvo e depende de Acessibilidade.
- Mão perdida por 0,2 s: solta o botão. Por 1,5 s: desliga os gestos, e é preciso mostrar a palma de novo. O controle continua autorizado até você desligar.
- Mão parada por 10 s: desliga os gestos. Mão cortada pela borda ou mal vista não inicia nada.
- Câmera travada por 0,5 s: solta o botão e desliga os gestos.

## Gravações

**Gravar pontos da mão** salva coordenadas, gestos e atraso, nunca imagem, em `~/iGesture Gravacoes`. O resultado de cada teste de alvos concluído também fica ali.

Para repassar uma gravação pelo motor atual, depois de rodar o teste uma vez:

```sh
DerivedData/GestureCheck "$HOME/iGesture Gravacoes/gravacao_DATA.jsonl"
```

## Pendente

Os limiares foram testados só com uma mão sintética. Precisão, conforto e atraso dependem de teste físico.
