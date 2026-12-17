# iGesture — time de desenvolvimento

## Missão

Construir um app nativo para macOS que permita controlar o cursor e ações comuns com gestos das mãos, com resposta previsível, baixa fadiga e privacidade local. O primeiro alvo é o MacBook Pro M2 Pro do usuário; iPhone, iPad, AirPods e sensores dedicados entram como recursos auxiliares ou expansões.

O vídeo do Instagram é referência visual. Ele não comprova que os gestos mostrados controlem o macOS de forma confiável.

## Composição

O orquestrador é responsável por priorização, arquitetura, interfaces entre módulos, integração e decisão final. Os especialistas recebem tarefas delimitadas e devolvem alterações ou análises revisáveis.

| Papel | Modelo recomendado | Responsabilidade e entrega |
|---|---|---|
| **Orquestrador / arquiteto** | `gpt-6.3-astra` | Divide trabalho, define contratos, integra resultados e aprova cada etapa. |
| Visão computacional | `gpt-6.2-astra` | Câmera, detecção de mãos, landmarks, confiança, suavização e calibração. |
| Engenharia macOS | `gpt-6.2-sol` | App Swift, permissões, envio de eventos, cursor e coordenação com o sistema. |
| Interação e ergonomia | `gpt-6.1-terra` | Vocabulário de gestos, feedback visual, prevenção de falsos acionamentos e conforto. |
| QA e privacidade | `gpt-6.3-astra` | Plano de validação em hardware, confiabilidade, latência, privacidade e recuperação. |
| Produto e arquitetura | `gpt-6.2-astra` | Escopo por fase, critérios de avanço, interfaces e documentação. |

São escolhas recomendadas por tarefa, não uma garantia de roteamento: cada execução deve confirmar quais modelos o runtime disponibiliza e atribui.

## Regras de coordenação

1. O orquestrador mantém a fonte de verdade e define interfaces antes de dividir implementação.
2. Uma pessoa/agente é dona de cada módulo. Mudanças em contratos compartilhados passam pelo orquestrador.
3. Trabalho independente pode ocorrer em paralelo; decisões que alterem a arquitetura, permissões ou eventos do macOS são integradas em sequência.
4. Nenhum agente afirma que câmera, gestos, latência ou conforto funcionam sem validação física correspondente.
5. Relatórios distinguem claramente análise de código, teste simulado e observação no Mac real.
6. Toda execução termina com decisões, alterações, limitações e próximos passos.
7. Manter o escopo mínimo; não adicionar dependências sem uma vantagem concreta demonstrada.

Na formação do time, cinco subagentes prepararam o plano em duas ondas. Na primeira implementação, quatro especialistas trabalharam (engenharia macOS, visão computacional, interface e QA/privacidade); o limite de concorrência foi respeitado.

## Direção técnica inicial

- Linguagem e app: **Swift**, com **SwiftUI** para preferências e indicadores e **AppKit** onde for necessário integrar com o desktop.
- Captura: **AVFoundation**.
- Primeiro reconhecedor a comparar: **Apple Vision**, que expõe pontos/landmarks da mão.
- Alternativa: **MediaPipe Tasks Vision**, que dispõe de pacote Swift para Macs Apple Silicon e reconhecimento em streams ao vivo.
- Eventos de cursor: avaliar **Core Graphics / CGEvent**, com a permissão necessária do macOS.
- Processar vídeo localmente; não gravar imagens por padrão.

O Vision é o ponto de partida por integrar-se ao stack da Apple. O MediaPipe também é candidato viável; o projeto deve comparar estabilidade e latência no enquadramento real do usuário antes de escolher definitivamente. Nenhum dos dois foi medido neste Mac ainda.

## Vocabulário inicial

Este é um ponto de partida para o Playground, sujeito a calibração com o usuário:

| Estado/gesto | Ação |
|---|---|
| Palma aberta sustentada por cerca de 0,6 s | Ativar/suspender o ponteiro no ar |
| Indicador apontado | Mover cursor |
| Pinça rápida, polegar + indicador | Clique esquerdo |
| Manter a mesma pinça enquanto move | Arrastar; soltar para largar |
| Pinça polegar + médio | Clique secundário |
| Indicador + médio juntos, movimento vertical | Rolar; congelar cursor durante o gesto |
| Mão sai da zona de rastreamento | Suspender entrada e liberar qualquer botão pressionado |

Tempos e limiares são parâmetros iniciais, não requisitos já validados. O sistema deve mostrar quando está ativo, arrastando ou rolando, e oferecer pausa imediata pelo teclado ou menu. Evitar movimentos grandes ou braço estendido por longos períodos.

Voz e haste dos AirPods são candidatas para mídia e volume. Movimento da cabeça pode ser um modo alternativo de apontamento; não usar cabeça ou olhar como scroll/clique por permanência no uso normal. O Vision Pro controla visionOS com olhos e gestos, mas não será pré-requisito nem controle nativo universal do Mac.

## Interfaces para reduzir conflitos

| Módulo | Dono inicial | Limite |
|---|---|---|
| `CameraSource` | Engenharia macOS | Entrega frames e estado de autorização da câmera. |
| `HandTracker` | Visão computacional | Frames → landmarks com confiança; não envia eventos do sistema. |
| `GestureEngine` | Interação + visão | Landmarks → estados/gestos; sem dependência de AppKit. |
| `CoordinateMapper` | Engenharia macOS | Coordenadas da câmera → coordenadas de tela/monitores. |
| `PointerOutput` | Engenharia macOS | Recebe comandos tipados e os envia ao macOS quando autorizado. |
| `SessionCoordinator` | Orquestrador | Ativação, pausa, permissões e recuperação de falhas. |
| `Diagnostics` | QA | Métricas e registros sem guardar vídeo por padrão. |

Só o responsável de engenharia macOS altera a estrutura do projeto Xcode na fundação. Os demais módulos podem avançar em paralelo depois de aprovadas as interfaces.

## Fases e critérios de avanço

| Fase | Entrega | Gate |
|---|---|---|
| 0. Fundação | Repositório, projeto Xcode e contratos | Estrutura e permissões revisadas |
| 1. Rastreamento | Prévia local da câmera e esqueleto da mão | Mão rastreada de forma estável no enquadramento real |
| 2. Playground | Cursor virtual, pinça, clique e arrasto dentro do app | Interação repetível sem eventos do sistema |
| 3. Controle global | Cursor/clique/arrasto no macOS | Permissão explícita e recuperação segura ao perder tracking |
| 4. Rolagem e vários monitores | Gestos de scroll e mapeamento de telas | Sem saltos e sem ações involuntárias na validação física |
| 5. Beta | Calibração, ajustes e uso prolongado | Usuário confirma conforto e utilidade |
| 6. Expansões | Voz, mídia, cabeça, iPad/iPhone ou sensor dedicado | Cada expansão justificada e validada separadamente |

## Plano de validação proposto

QA deve medir na máquina real, sem confundir metas com resultados:

- Latência mediana e P95 entre movimento e resposta.
- Taxa de acerto em alvos de interface de tamanhos variados.
- Cliques falsos por período de uso e arrastos concluídos.
- Tempo de liberação quando a mão some do quadro ou o app pausa.
- Mudança de luz, distância, contraluz, postura e uso de monitor externo.
- CPU, memória, temperatura e estabilidade numa sessão longa.
- Usabilidade com o cotovelo apoiado e gestos pequenos.

As metas numéricas só devem ser fixadas depois de uma medição de referência. O iPhone pode ser usado como câmera externa de validação se o modelo e a configuração permitirem; isso não o torna automaticamente um sensor de controle do macOS.

## Estado atual

- App de barra de menus com boas-vindas, Ajustes nativos, ícone do Icon Composer e cursor próprio.
- Janela de desenvolvimento só por `open igesture://dev`.
- Duas mãos, várias câmeras, vários monitores, trava contra tremor e encaixe em botões.
- Lógica verificada com mãos sintéticas em `Checks/main.swift`.
- Zoom com duas mãos, mostrar a mesa, magnetismo de texto e sliders, tutorial interativo.
- Próximos: inércia na rolagem, app de câmera para iPad, AirPods como sensor de direção da cabeça.
