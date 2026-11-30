# Ferramentas de escrita no Android

As opções ficam em **Mais ferramentas**, na barra do editor de página única e
de rolagem contínua. Não alteram a barra do Windows.

## 1. Escrita ampliada

Abra **Escrita ampliada**. A faixa inferior amplia uma região da folha, indicada
por um retângulo azul. Escreva nessa faixa com a S Pen; os traços aparecem na
própria página e usam o mesmo salvamento, desfazer/refazer e sincronização.

- **Posicionar janela na folha**: toque no ponto desejado da página.
- As setas deslocam o trecho; **Próxima linha** volta à margem esquerda e desce.
- A ampliação da faixa varia de 1,5× a 4×, independente do zoom da página.
- **Avanço automático** é opcional: avança após levantar a caneta perto da borda
  direita, nunca no meio de um traço.
- Dedos não escrevem na faixa; o botão de borracha da S Pen é encaminhado ao
  mesmo editor utilizado na folha.

## 2. Gestos de desfazer e refazer

Toque rapidamente com **dois dedos juntos** para desfazer e **três dedos juntos**
para refazer, na folha ou na área de escrita ampliada. Arrastar, pinçar, segurar
ou usar quatro dedos não aciona o histórico. A caneta em contato e um intervalo
curto após levantá-la bloqueiam esses gestos para reduzir acionamentos pela palma.

É possível desativá-los em **Mais ferramentas**. Os botões normais continuam
disponíveis. Ao ativar outra página, o primeiro toque apenas a seleciona;
gestos posteriores atuam no histórico dessa página.

## 3. Posição da barra

Em **Posição da barra**, escolha em cima, embaixo, esquerda ou direita. A
preferência fica salva neste aparelho, fora dos cadernos e da sincronização.
Nas laterais, deslize a barra para acessar mais ferramentas.

## 4. Manuscrito para texto

Selecione a escrita com o laço e escolha **Converter manuscrito**. No primeiro
uso, autorize o download do modelo de português (aproximadamente 20 MB). Depois,
o reconhecimento funciona no aparelho, sem conexão. O reconhecimento usa os
traços feitos com a caneta, não fotos ou o conteúdo impresso de PDFs.

Toque em **Reconhecer escrita**, revise/corrija o resultado e depois em
**Inserir texto**. Por padrão, o manuscrito é preservado e o texto é inserido em
espaço livre. Desmarque **Manter manuscrito** para substituí-lo. Desfazer restaura
a operação inteira. Se não houver espaço ou a página mudar durante a revisão,
nenhum traço é removido. Para melhorar a precisão, selecione uma linha por vez.

O modelo usa o [ML Kit Digital Ink Recognition](https://developers.google.com/ml-kit/vision/digital-ink-recognition/android).
Os traços não são enviados ao serviço de reconhecimento. A sincronização normal
dos cadernos continua seguindo as configurações existentes do InkSync.

## Verificação no tablet

1. Instale `dist/InkSync-Android-Latest-debug.apk` como atualização, sem
   desinstalar a versão anterior.
2. Confira escrita, pressão e borracha na faixa ampliada; feche e reabra a página.
3. Use dois/três dedos; depois confirme que pinça, arrasto e apoio da palma não
   acionam desfazer. Repita em rolagem contínua e após trocar de página.
4. Teste as quatro posições da barra em retrato e paisagem; reinicie o aplicativo
   para conferir a preferência.
5. Baixe o modelo, desligue o Wi-Fi e converta uma linha. Revise antes de inserir.
   Teste preservar, substituir, desfazer e refazer. A precisão com a caligrafia
   real deve ser avaliada no tablet.
6. Reconecte e confira no Windows os traços/textos salvos no Android.
