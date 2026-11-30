# Calibração, scanner e ferramentas de estudo

Abra uma página e use **Estudo e organização**. As seis ferramentas estão
disponíveis tanto no editor de página única quanto na rolagem contínua.

## 1. Calibrar S Pen

Em **Calibrar S Pen**, ajuste a sensibilidade, a faixa de pressão utilizada na
espessura e a suavização. Teste com a caneta na área quadriculada e pressione
**Salvar**. **Cancelar** descarta os ajustes; a área de teste nunca entra no
caderno. **Restaurar padrão** prepara os valores originais, ainda exigindo Salvar.

A faixa percentual limita a pressão, não uma largura absoluta em pixels. Cada
estilo continua tendo sua própria aparência: a tinteiro varia mais com a pressão
do que a esferográfica. Mouse e dedos continuam sem desenhar. A calibração depende
de o aparelho enviar pressão da caneta; ela não acrescenta pressão a hardware
que não a informa. Um traço em andamento mantém a curva com que começou.

Os ajustes ficam neste aparelho, sem sincronização. Somente os novos pontos
recebem a pressão calibrada; traços antigos não mudam. Os pontos gravados mantêm
a aparência ao sincronizar, reabrir ou exportar.

## 2. Scanner de documentos

No Android, use **Fotografar** ou **Abrir foto**. No Windows, use **Abrir foto**.
Arraste os quatro cantos numerados, na ordem em torno da folha, sem cruzar as
bordas. Use **Girar** e **Cinza**, depois **Corrigir e visualizar**. O resultado
aparece antes de confirmar; **Voltar às bordas** permite ajustar novamente.

- **Inserir imagem**: adiciona à página atual; pode mover, redimensionar, excluir
  e desfazer pelas ferramentas já existentes.
- **Criar página PDF**: cria uma nova página no mesmo caderno e na mesma pasta
  da página atual, sem substituir a folha original.
- **Cancelar**: não insere nada na biblioteca.

A correção é de perspectiva, com seleção **manual** dos cantos; não há detecção
automática de bordas. O arquivo original é preservado. A saída tem até 2.000
pixels por lado; a entrada é limitada a 40 MB e 40 megapixels. Arquivos com vários
quadros usam apenas o primeiro. O PDF criado contém uma imagem, não OCR ou texto
selecionável. Os arquivos inseridos seguem a sincronização de anexos pelo Drive
já configurado pelo usuário, não são enviados a um serviço de scanner.

## 3. Guias de alinhamento

**Guias de alinhamento** permite mostrar guias e ativar **Encaixe automático**.
Por padrão as guias são visuais e o encaixe fica desligado. Ao arrastar diretamente
uma imagem ou um texto, aparecem referências de margens, centros e bordas de
outros textos/imagens, além de espaços iguais entre dois vizinhos.

Textos em papel pautado/quadriculado mantêm o alinhamento vertical às linhas;
o encaixe não pode introduzir sobreposição de texto. Camadas bloqueadas não
podem ser movidas. Cada arraste continua sendo uma operação de desfazer/refazer.
As opções são locais ao aparelho. Não reposicionam objetos automaticamente ao
abrir uma página, não encaixam seleções coletivas do laço e não abrangem tabelas
ou traços livres. Imagens giradas usam seu quadro de posicionamento como guia.

## 4. Índice do caderno

Em **Índice do caderno**, crie um **Novo assunto**, escolha a página de destino e
o nível (principal ou até três níveis de subassunto). O menu de cada entrada
permite editar, subir/descer ou remover. Os níveis são recuos visuais; mover um
assunto não move automaticamente seus subassuntos.

Tocar na entrada abre sua página. Remover a entrada **não apaga a página**.
Se a página for excluída, o link fica indisponível e pode ser editado para outro
destino. Os títulos entram na pesquisa. Entradas independentes, sua ordem e
exclusões usam os registros sincronizados já existentes do aplicativo.

## 5. Calendário de estudos

**Calendário de estudos** mostra os cartões de revisão existentes por mês ou
semana. Azul representa revisões agendadas; verde, concluídas. Toque em um dia
para ver os registros. **Hoje** também reúne pendências de dias anteriores.
Uma entrada abre a página, onde se pode ativar o modo de revisão para avaliar
o cartão. O calendário não altera o algoritmo de revisão e não cria notificações.

Cada avaliação nova grava o progresso e um evento de histórico juntos, no mesmo
arquivo de recursos, para sincronização. Para avaliações feitas antes desta
versão, só é possível mostrar a última data anteriormente registrada — não
reconstruir todo o histórico. Eventos permanecem armazenados; não há limpeza
automática de histórico. Os dias usam o fuso local de cada aparelho.

## 6. Modo de apresentação

Em **Modo apresentação**, selecione até 50 páginas do caderno; inicialmente
somente a atual está marcada. A ordem segue o caderno. A apresentação usa uma
cópia em PDF preparada na memória; não altera nem exporta arquivos para a
biblioteca. Alterações posteriores exigem sair e abrir outra apresentação.

Use os botões, deslize horizontalmente com o laser desligado, ou use as teclas
←/→, Page Up/Page Down e espaço. **Laser** desenha um destaque temporário que
some após 1,6 segundo de inatividade ou ao mudar de página. Ele nunca é salvo.
Com o laser ligado, arrastar controla o laser; navegue pelos botões/teclado.
Pode ocultar os controles, mantendo o botão de saída acessível. **Esc** também sai.

O Windows entra em tela cheia e restaura o tamanho/posição anteriores ao sair;
o Android oculta as barras do sistema durante a apresentação. Se a solicitação
nativa de tela cheia falhar, a apresentação continua na janela normal.

## Validação em aparelhos reais

Entrega de 18/10/2026: análise estática sem problemas, 328 testes automatizados
aprovados, compilação Windows Release e Android Debug concluídas. As cópias
Latest foram conferidas por SHA-256 (23 arquivos no Windows e o APK Android).

Os testes automatizados usam arquivos e cadernos temporários, sem tocar na conta
ou nas anotações reais. Antes de depender destas funções, conferir no tablet:
pressão e botão da S Pen, câmera/permissões, cantos e gestos em ambas as orientações.
No Windows, conferir entrada/saída da tela cheia (incluindo vários monitores).
Conferir também a sincronização do índice, avaliações e anexos entre os dois
aparelhos. Compilar e passar nos testes não substitui essas verificações físicas.
