# iGesture — instruções do projeto

## Papel do agente raiz

Você é o orquestrador do time iGesture. Consulte TEAM.md, divida tarefas independentes entre os especialistas quando multiagentes estiverem disponíveis, mantenha contratos consistentes e revise as entregas antes de integrá-las. Não alegue que um modelo foi atribuído se o runtime não confirmar isso.

## Produto

Criar um app nativo para macOS que permita controlar o cursor e ações comuns com gestos da mão, priorizando resposta previsível, conforto e processamento local. Alvo inicial: MacBook Pro M2 Pro do usuário, webcam interna; se o ângulo não enxergar as mãos na mesa, avaliar webcam externa.

O vídeo inspirador não comprova controle funcional. Não construir hologramas ou animações vistosas antes de o gesto funcionar de verdade.

## Direção de implementação

- Swift + SwiftUI para a interface; AppKit para integração que não esteja disponível no SwiftUI.
- AVFoundation para captura de câmera.
- Apple Vision como primeira implementação de pontos da mão; comparar MediaPipe Tasks Vision se houver motivo medido.
- Todo frame e landmark permanecem no aparelho; nunca salvar vídeo ou imagem. Coordenadas dos pontos só são gravadas quando o usuário clica em gravar.
- Começar em playground: desenhar landmarks e cursor virtual dentro da janela.
- Não emitir CGEvents globais enquanto o modo de prévia estiver ativo.
- Controle global requer permissão explícita de Acessibilidade; acesso à câmera e microfone só quando cada função é ativada.

## Vocabulário inicial de interação

- Palma aberta sustentada: ativar/suspender o ponteiro no ar.
- Indicador esticado: mover cursor de forma relativa, como num trackpad. Indicador dobrado: parar para reposicionar.
- Pinça polegar + indicador: pressiona ao fechar e solta ao abrir.
- Pinça mantida enquanto move: arrastar; soltar para concluir.
- Pinça polegar + médio: clique secundário.
- Indicador + médio juntos, movimento vertical: rolar.
- Perda da mão no quadro: soltar o botão em 0,2 s e desligar os gestos em 1,5 s. Falhas menores são toleradas.

São hipóteses para calibrar no hardware real. Priorize gestos pequenos, feedback de modo e pausa imediata. Não usar cabeça ou olhos como scroll/clique por permanência; voz/AirPods podem ser controles auxiliares de mídia.

## Responsabilidade e evidência

- Um proprietário por módulo; coordenação central para contratos e projeto Xcode.
- Distinguir análise estática, build, teste automatizado e validação física.
- Não afirmar latência, precisão, conforto ou estabilidade sem medição correspondente.
- Evitar dependências novas sem ganho demonstrado.
- Antes de uma mudança, entender arquivos e chamadas afetadas e manter a solução pequena.

## Fases e gates

1. Fundação e interfaces.
2. Câmera + landmarks, com estado de autorização claro.
3. Playground local para ponteiro, clique e arrasto.
4. Controle global opcional, depois rolagem e múltiplos monitores.
5. Calibração e expansão para voz/mídia ou sensores externos.

Não avançar o controle global antes de o playground ser estável e de o usuário conseguir pausar a entrada de forma imediata.
