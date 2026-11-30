# Camadas, reconhecimento, revisão e arquivos offline

Atualize Android e Windows para usar o mesmo formato de documento (versão 10).
Abra **Mais ferramentas → Estudo e organização** no editor. Os comandos funcionam
na página única e na página ativa da rolagem contínua.

## 1. Camadas da página

- **Criar camada** e dar um nome; tocar no nome para definir onde novos traços,
  textos e imagens serão inseridos.
- O olho oculta o conteúdo sem excluí-lo; o cadeado impede edição, borracha,
  seleção e limpeza. Desfazer/refazer fica indisponível se aquela operação
  alteraria uma camada oculta ou bloqueada: desbloqueie para recuperar a operação.
- Selecione itens com o laço, abra Camadas, escolha uma camada e use
  **Mover seleção para a camada ativa**.
- Definições pertencem à página e sincronizam. Modelos e duplicações de páginas
  preservam essas definições. A camada ativa é uma preferência da sessão.
- O PDF exportado contém somente as camadas visíveis. O documento original e o
  backup continuam completos. Ocultar não é um mecanismo de privacidade.
- São camadas de organização/visibilidade; a ordem de pintura continua sendo
  Fundo/Meio/Frente para traços, imagens e textos. O fundo PDF não é apagado.

## 2. Grupos persistentes

O laço seleciona conjuntamente traços, textos e imagens. No menu da seleção,
use **Agrupar seleção**. Depois, laçar parte de um grupo seleciona seus membros.
Mover, copiar, duplicar, redimensionar e excluir a seleção tratam o conjunto.
**Desagrupar seleção** desfaz a associação, sem excluir objetos.

Grupos persistem no documento e na sincronização. Cópias recebem um novo grupo,
sem vincular original e cópia. Um grupo que inclui membros bloqueados/ocultos não
pode ser selecionado parcialmente pelo laço. Edição de texto ou imagem pela
ferramenta específica continua sendo edição do objeto individual.

## 3. Manuscrito pesquisável

No Android, use **Tornar manuscrito pesquisável**. Na primeira vez, confirme o
download do modelo de português. O reconhecimento posterior é local. Revise o
texto e toque em **Salvar para pesquisa**; a escrita original não é substituída.

A lupa da biblioteca passa a encontrar esse texto também no Windows após a
sincronização dos metadados. Não é um reconhecimento contínuo durante a escrita.
Ao modificar os traços, o índice anterior fica inválido para não mostrar texto
apagado; execute o comando novamente. Desenhos também podem ser interpretados
incorretamente: confira o resultado.

## 4. Extrair texto de imagem

Selecione uma imagem ou recorte inserido na página e use
**Extrair texto da imagem selecionada**. Revise e confirme para inserir um bloco
de texto editável numa área livre. A imagem original permanece intacta.
Se o texto não couber ou a camada estiver bloqueada, ele é copiado para a área de
transferência, com aviso, para colar em outra página.

Android usa o modelo latino incluído no aplicativo; Windows usa o OCR do sistema
e precisa ter um idioma de reconhecimento instalado. Nenhuma imagem é enviada
a um serviço de IA para reconhecimento. O texto inserido sincroniza como texto
comum. Imagens muito grandes podem exigir recorte antes de reconhecer.

Referências de implementação:
[ML Kit Android](https://developers.google.com/ml-kit/vision/text-recognition/v2/android)
e [OCR do Windows](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr.ocrengine).

## 5. Revisões programadas

Crie um cartão de resposta como antes. No modo de revisão, revele a resposta e
use **Avaliar cartão revelado**:

- **Errei**: novamente em 10 minutos.
- **Difícil**: inicialmente 1 dia; depois aumenta lentamente.
- **Fácil**: inicialmente 3 dias; depois aumenta o intervalo, limitado a 365 dias.

**Revisões programadas** lista cartões pendentes e futuros e abre a página de
origem. Cartões/páginas excluídos não aparecem na fila. A programação sincroniza
separadamente da área de cobertura do cartão. Datas são armazenadas em UTC e
exibidas no horário local. Não há notificações do sistema ou lembretes em segundo
plano nesta versão; consulte a fila no aplicativo.

## 6. Espaço e arquivos offline

Na biblioteca, abra **Conta → Espaço e arquivos offline**. A tela mostra bytes
locais das páginas e anexos referenciados, totais por caderno e arquivos PDF,
imagem e áudio. Não é uma medição da cota do Drive nem de todos os caches do SO.
Arquivos compartilhados contam uma vez no total geral e em cada caderno usuário.

**Manter caderno offline** protege seus anexos, inclusive os novos. Um arquivo
também pode ser fixado individualmente. Desafixar não apaga nada. Downloads
pendentes exigem Drive conectado e um arquivo já enviado pelo outro aparelho.

**Remover só deste aparelho** pede confirmação e, antes de agir:

1. Sincroniza os metadados e recusa alterações ainda pendentes.
2. Recusa arquivos fixados ou gravações não finalizadas.
3. Consulta o Drive atualmente conectado, sem confiar num ID em cache.
4. Compara nome, tamanho e MD5 do conteúdo remoto com o local.
5. Reconfere o estado local; persiste a preferência de não baixar automaticamente.
6. Remove somente o binário local. Nunca envia uma exclusão ao Google Drive.

Falhas de conexão, cópia ausente ou conteúdo divergente mantêm o arquivo local.
**Baixar novamente** recupera a cópia; fixar o arquivo também solicita download.
As preferências são específicas de cada aparelho e não entram no Back4App.
As anotações/JSON não podem ser removidas por essa tela.

Os testes de segurança usam arquivos temporários e um Drive simulado. Reconhecimento
real com S Pen/imagens e transferências em contas reais precisam ser conferidos
nos aparelhos. Não foi feita limpeza de arquivos reais durante a implementação.
