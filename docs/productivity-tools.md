# Retomar leitura e ferramentas de produtividade

Atualize Windows e Android. Os novos recursos usam os registros independentes
já sincronizados; as preferências de interface não são enviadas à nuvem.

## 1. Retomar de onde parou

Ao abrir o aplicativo na mesma conta, as abas da última sessão aberta são
recuperadas (até oito), junto com a aba selecionada e a página visitada.
O zoom e o deslocamento são lembrados na página única e na rolagem contínua.
Abas de cadernos removidos são ignoradas; uma página removida leva ao caderno.
Voltar deliberadamente à biblioteca ou fechar a última aba encerra a sessão:
na próxima abertura o aplicativo permanece na biblioteca.

As posições são salvas após uma pausa curta no movimento e ao sair da tela.
Uma interrupção abrupta pode perder o último meio segundo de navegação.
Cada aparelho mantém suas próprias posições e sua configuração da barra.
O modo de página única/contínua continua sendo a configuração do caderno.

## 2. Texto de PDF

Numa página de PDF, abra **Mais ferramentas → Estudo e organização → Ler e
pesquisar texto do PDF**. Este modo abre o arquivo original, inicialmente na
página atual. Não altera a escrita nem o arquivo original.

- Busque uma palavra e use as setas para navegar entre os resultados.
- No Windows, selecione com o mouse; no Android, pressione uma palavra e ajuste
  as alças. Use **Copiar seleção** ou o menu de seleção.
- **Destacar seleção** guarda a marcação; ela aparece também no fundo PDF do
  editor e na exportação. **Destaques do PDF** permite navegar/remover marcas.
- Os destaques pertencem ao arquivo: páginas que reutilizam o mesmo PDF mostram
  as mesmas marcas. Removê-las não apaga o texto do PDF.

Funciona com PDFs que têm texto extraível e permitem cópia. Não faz OCR automático
de documentos escaneados. Para eles, use o recorte e a extração de texto de imagem
já existentes. O PDF precisa estar baixado neste aparelho. As anotações da folha
não são mostradas nesse modo dedicado; volte ao editor para vê-las.

## 3. Etiquetas

No editor, **Estudo e organização → Etiquetas da página** permite adicionar e
remover etiquetas de até 40 caracteres. Espaços repetidos e maiúsculas são
normalizados. Cada etiqueta da página é um registro separado: etiquetas
diferentes criadas offline não se substituem entre si.

Na biblioteca, **Conta → Páginas por etiqueta** pesquisa e filtra páginas de
todos os cadernos. Ao escolher várias etiquetas, aparecem páginas com todas elas.
A pesquisa geral da biblioteca também encontra etiquetas. Duplicar uma página
preserva suas etiquetas; removê-las gera uma exclusão sincronizável.

## 4. Tabelas editáveis

No editor, **Estudo e organização → Inserir tabela**. Digite nas células do
editor da tabela, adicione linhas/colunas e ajuste largura e altura das linhas.
Toque numa célula da folha para reabrir a edição nessa célula; use a alça de
quatro setas para mover a tabela. Ela permanece dentro dos limites da página.

- Até 20 linhas e 10 colunas, limitadas também pela altura da folha.
- **Salvar tabela** confirma; **Cancelar** não altera o conteúdo salvo.
- Os botões de remover linha/coluna só removem a última se estiver vazia.
- Excluir a tabela exige confirmação. Textos maiores podem ficar recortados na
  célula: aumente a altura/largura; o conteúdo completo permanece no editor.
- Tabelas entram na pesquisa, na duplicação, nos modelos e no PDF exportado.
- São objetos independentes dos traços; nesta versão não entram no laço,
  nas camadas de tinta nem no desfazer/refazer da caneta.
- Se uma tabela mudar pela sincronização durante sua edição, o salvamento
  recusa sobrescrevê-la e mantém o texto no diálogo para copiar/reabrir.

## 5. Personalizar a barra

**Mais ferramentas → Personalizar barra**: marque os botões/grupos visíveis e
use as setas para mudar a ordem. **Restaurar padrão** permite recuperar tudo.
Desfazer, refazer, ações contextuais de seleção e Mais ferramentas permanecem
acessíveis. Ações de texto só aparecem durante a edição, como antes.

Android e Windows possuem opções próprias. No Android, caneta, marca-texto e
borracha podem ser ocultados/reordenados individualmente; o menu Imagens reúne
as ações de imagem. No Windows, os atalhos de selecionar/inserir/colar imagem
são separados e as canetas continuam no menu de desenho.

## 6. Diagnóstico da sincronização

Na biblioteca: **Conta → Detalhes da sincronização**. Mostra a última confirmação
dos cadernos, páginas alteradas localmente, exclusões aguardando confirmação e
o estado observado das transferências de PDF/imagem/áudio.

**Atualizar diagnóstico local** apenas relê os dados. **Sincronizar agora** tenta
enviar/baixar usando as mesmas regras de sincronização do aplicativo. Não apaga
arquivos. O painel distingue um arquivo local de uma presença observada no Drive,
e avisa quando ainda não houve verificação nesta sessão ou o Drive está desconectado.
Uma confirmação anterior não prova que outro aparelho não tenha novas alterações.
Modelos, nomes de cadernos e outros recursos globais podem gerar pendência geral
mesmo sem uma página individual pendente.

## Verificação

Em 16/10/2026, `flutter analyze --no-pub` terminou sem problemas e
`flutter test --no-pub --concurrency=2` passou nos 287 testes da suíte.

Há testes de preferências, recuperação de posição, etiquetas/exclusões,
concorrência de tabelas, geometria de destaques, diagnóstico e exportação de texto
de tabela, além de extração real de texto com o motor PDF local. A sincronização
em contas reais e os gestos de seleção na S Pen/tablet ainda devem ser conferidos
nos aparelhos. Nenhuma anotação do usuário foi apagada durante esses testes.
