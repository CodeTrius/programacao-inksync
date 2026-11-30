# Zoom por gesto — 01/11/2026

Correção do deslocamento seguido de retorno da folha durante a pinça na
rolagem contínua (páginas de uma pasta ou páginas do mesmo PDF).

- O tamanho da folha acompanha o gesto diretamente, sem animação de 140 ms.
- O ponto entre os dedos é convertido para coordenadas locais do editor.
- O ponto de ancoragem é uma posição na página, respeitando os cabeçalhos e
  espaços entre páginas, que não aumentam com o zoom.
- O deslocamento horizontal e vertical é resolvido durante o layout, antes da
  pintura. Eventos recebidos no mesmo quadro usam a mesma referência do gesto.
- A pinça suspende as rolagens independentes e a atualização visual da nuvem.
  A sincronização continua, e uma atualização visual pendente pode ser aplicada
  no próximo ciclo após o gesto.
- Soltar apenas um dedo não retoma a rolagem anterior. Um novo toque com um dedo
  permite rolar normalmente.
- A largura da área de rolagem lateral tem margens fixas, com limites sem rebote.

Validação: 22 testes aprovados em `continuous_notebook_editor_test.dart`,
`notebook_ink_editor_gesture_test.dart` e `pen_performance_test.dart`.
Os novos cenários medem a posição da folha já no primeiro quadro de cada gesto,
na primeira página e em outra página, incluindo ampliação, redução, limites de
zoom, retirada dos dedos e retomada da rolagem com um dedo.
`flutter analyze --no-pub` também concluiu sem problemas.

O APK `dist/InkSync-Android-Latest-release.apk` foi compilado e instalado por
atualização no SM-X610. A abertura restaurou as anotações existentes, sem erros
Flutter ou AndroidRuntime registrados no processo durante a conferência.

Conferência física: ampliar e reduzir com dois dedos na folha atual e em uma
página mais adiante; soltar um dedo antes do outro e verificar se há salto.
