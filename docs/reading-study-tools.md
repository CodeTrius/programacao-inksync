# Navegação, revisão e arquivos recebidos

Atualize Windows e Android para usar estes recursos. Os testes usam arquivos
temporários; o recebimento pelo menu Compartilhar precisa ser conferido no tablet.

## 1. Sumário do PDF

Abra uma página de PDF e escolha **Mais ferramentas → Estudo e organização →
Ler e pesquisar texto do PDF**. No leitor, use **Ferramentas do PDF → Sumário do
PDF**. O painel lateral lista os capítulos incorporados no arquivo, permite
filtrar pelo título e saltar ao destino. Títulos sem destino servem de agrupamento.

PDFs sem índice incorporado mostram um aviso; o InkSync não inventa capítulos nem
confunde o índice impresso da primeira página com um sumário navegável.

## 2. Resumo dos destaques

No mesmo leitor: **Ferramentas do PDF → Criar resumo dos destaques**. Confirme
para criar novas páginas na raiz do caderno. Os trechos são copiados integralmente,
ordenados por página/posição, com links **Fonte: página…** para o PDF original.
Não usa IA nem altera o arquivo original. Trechos longos continuam em novas folhas.

O resumo é uma cópia editável naquele momento, não uma página que muda sozinha
quando os destaques mudam. Uma nova execução cria outro resumo. Se uma falha de
disco interromper a criação, confira as folhas já criadas antes de repetir.
O PDF exportado contém o texto e a referência da fonte; os links de volta ao
arquivo funcionam dentro do InkSync, não como links externos no PDF exportado.

## 3. Minimapa

Na barra superior da página: **Opções de leitura → Mostrar minimapa**. A miniatura
fica no canto superior direito; a área azul indica a região visível. Toque em um
ponto para centralizá-lo. Na rolagem contínua o mapa corresponde à **página ativa**;
toque na folha desejada para mudar a página ativa. Ele não troca de folha sozinho.

O mapa mostra papel, PDF, imagens, textos e traços visíveis. Objetos de organização
como tabelas, cartões e listas ainda não são desenhados na miniatura. O minimapa
não aceita escrita nem muda os traços. A preferência fica salva neste aparelho.

## 4. Listas de tarefas

No editor: **Mais ferramentas → Estudo e organização → Inserir lista de tarefas**.
Dê um nome e adicione até 40 itens. Na folha, toque na caixa para marcar/desmarcar.
Use o lápis da lista para editar textos, adicionar/remover tarefas, subir/descer
itens, renomear e deslocar o bloco. O deslocamento avança em passos dentro da folha.

As alterações no diálogo são salvas imediatamente. Excluir a lista inteira pede
confirmação. Cada tarefa é um registro independente: alterações em tarefas
diferentes podem ser mescladas entre aparelhos. Uma versão obsoleta é recusada
para não sobrescrever uma edição recebida durante o salvamento.

Listas entram na busca, duplicação, modelos e exportação PDF. No PDF os itens são
estáticos; uma lista comprida é reduzida para caber na área. Na folha é possível
rolar os itens dentro do bloco. Como tabelas, são independentes do desfazer da
caneta, das camadas de tinta e do laço.

## 5. Compartilhar com InkSync no Android

Em outro aplicativo, escolha um PDF ou imagem e use **Compartilhar → InkSync**.
Após entrar na conta, a caixa **Arquivos recebidos** fica disponível na biblioteca
(ícone de caixa de entrada). Se já estiver escrevendo, o aviso oferece **Abrir**,
sem fechar sua página nem importar automaticamente.

1. Escolha o caderno e a pasta de destino.
2. Toque em **Importar arquivo** ao lado do item.
3. Em PDFs, informe páginas como `1, 3-5` ou deixe vazio para todas.
4. Imagens viram novas páginas com uma imagem editável.

O aplicativo mantém uma cópia privada enquanto a importação está pendente. Ao
concluir, remove apenas essa cópia de entrada; o arquivo no aplicativo de origem
e a cópia importada no caderno permanecem. Descartar uma entrada exige confirmação
e não exclui páginas que já tenham sido importadas. Uma tentativa interrompida
deve ser retomada no mesmo destino e reaproveita os identificadores das páginas,
sem importar tudo novamente. A importação é local; o envio posterior continua
usando a sincronização normal e o Drive conectado pelo usuário.

Limites: até 20 arquivos por compartilhamento, 150 MB por arquivo, 500 MB na caixa
de entrada e imagens de até 40 megapixels. Formatos inválidos, acesso não concedido
ou PDFs protegidos por senha podem falhar, com aviso; nada deve substituir uma
anotação existente. Não recebe links da web como se fossem arquivos.

## 6. Modo noturno

**Opções de leitura → Modo noturno de leitura** funciona nas páginas, na rolagem
contínua e no leitor de texto PDF. Escurece o conteúdo por um filtro de exibição,
incluindo imagens e cores da escrita. Desative para conferir as cores originais.

Não muda o papel salvo, o PDF original, a exportação nem a aparência no outro
aparelho. A barra continua com o tema normal do aplicativo. Não é um tema escuro
global; é uma opção de leitura.

## Verificação nos aparelhos

- Compartilhe um PDF e uma imagem com o InkSync fechado e depois com ele aberto.
- Escolha uma pasta, importe páginas específicas e confirme no outro aparelho.
- Confira sumário, seleção, modo noturno e minimapa com a S Pen e com o mouse.
- Marque tarefas diferentes offline nos dois aparelhos e reconecte.
- Exporte uma página com resumo/lista e confira texto, referências e cores.

O recebimento nativo segue o fluxo de intents e URIs documentado pelo
[Android Developers](https://developer.android.com/develop/ui/compose/sharing/receive).
Não foi enviado nenhum arquivo real do usuário durante os testes automatizados.
