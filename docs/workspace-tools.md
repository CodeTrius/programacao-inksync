# Abas e ferramentas de estudo

Disponíveis no editor de página única e no editor contínuo, no Android e no Windows.
Abra **Mais ferramentas → Estudo e organização** para acessar os novos comandos.

## 1. Abas

- A biblioteca abre o caderno dentro de uma área com abas. Use **+** para escolher outro caderno ou página, inclusive de PDF.
- Até oito abas por sessão. O **×** fecha uma aba; a seta volta na navegação da aba atual.
- Antes de trocar ou fechar, a página é salva e uma gravação ativa é finalizada. Falhas de salvamento impedem a saída.
- A posição é preservada. O histórico de desfazer é mantido se o conteúdo da página não mudou em outra aba ou na sincronização.
- As abas não são sincronizadas entre aparelhos. A versão atual recupera a última
  sessão aberta no mesmo aparelho; veja o [guia de produtividade](productivity-tools.md).

## 2. Modelos personalizados

Use **Salvar página como modelo**, dê um nome e encontre o modelo em **Modelos e recortes**.
Ao usá-lo, escolha o caderno de destino: será criada uma nova página, sem substituir a atual.
O modelo inclui papel, dimensões, traços, textos, imagens, tabelas e fundo PDF. Não duplica áudio, links ou cartões de revisão.
Os itens editáveis ganham novos identificadores; imagens e PDF reutilizam seus arquivos.

## 3. Biblioteca de recortes

Selecione uma imagem na ferramenta de imagens e use **Guardar imagem nos recortes**.
Isso também funciona com recortes de PDF já inseridos na página.
É possível importar uma imagem diretamente na biblioteca. Toque num recorte para inseri-lo na página ativa;
ele continua podendo ser movido, redimensionado, apagado e desfeito como as demais imagens.

## 4. Links internos

Use **Adicionar link para página**, selecione o destino e arraste na folha para definir o retângulo do botão.
Toque no botão para abrir a página em uma aba. O destino pode estar em outro caderno.
Um destino removido ou ainda não sincronizado gera um aviso. Remova links em **Links, cartões e áudios**.

## 5. Cartões de revisão

Use **Cobrir resposta com cartão** e arraste sobre a resposta. A seleção não desenha nem movimenta a folha.
Em **Modo de revisão**, toque no cartão para revelar ou esconder a resposta.
Ao desligar a revisão, fica apenas o contorno; ao ligá-la novamente, todas as respostas ficam cobertas.
Os cartões não apagam os traços e podem ser removidos na lista **Links, cartões e áudios**.
Nesta versão, a área é definida na criação; para mudar a área, remova e crie novamente.
São coberturas de estudo, não proteção de dados: a resposta continua no documento e na exportação PDF.

## 6. Áudio com marcadores

- Escolha **Gravar áudio**, confirme o nome e autorize o microfone. Não há gravação automática.
- Uma faixa vermelha mostra o tempo e o botão **Parar e salvar**.
- Use o marcador da faixa para nomear um trecho. Traços feitos durante a gravação também criam marcadores, agrupados em intervalos de pelo menos dois segundos.
- Em **Links, cartões e áudios**, toque no áudio para reproduzir. Toque no horário de um marcador para ouvir daquele ponto; o ícone ao lado abre a página associada.
- A gravação é encerrada ao sair da aba/editor ou colocar o aplicativo em segundo plano. Não há gravação contínua com a tela bloqueada.
- A sessão é registrada antes de ligar o microfone e os marcadores recebem salvamentos intermediários. Após encerramento inesperado, **Recuperar arquivo local para sincronizar** tenta validar o arquivo. Recuperação não é garantida se o sistema interromper a finalização do contêiner de áudio.
- Os testes automatizados usam um gravador simulado. Permissão, captura e reprodução reais precisam ser conferidas nos dispositivos.

## Armazenamento e sincronização

Os metadados ficam em `InkSync/workspace-resources.json`, separados da tinta, e entram na mescla existente do Back4App.
Cada item possui identificador próprio, data de alteração e registro de exclusão para não reaparecer após a sincronização.
Imagens e PDFs dos modelos/recortes continuam usando os arquivos existentes do Google Drive.
Os áudios finalizados são arquivos M4A em `InkSync/audio-assets` e usam o Google Drive da conta configurada;
o Back4App recebe apenas informações e marcadores, não o arquivo de áudio.

Atualize os dois aparelhos e conecte o mesmo Google Drive para transferir os arquivos.
Sem Drive conectado, gravação e reprodução locais continuam disponíveis, mas o áudio não chega ao outro aparelho.
A remoção de um áudio o retira da lista sincronizada; nesta versão, não elimina automaticamente o arquivo físico local ou remoto.
