# Escrita, trechos e acesso rápido

Os comandos ficam em **Estudo e organização**. Windows e Android compartilham
as funções de escrita. Lembretes e widget são exclusivos do Android.

## 1. Inserir espaço entre anotações

Escolha **Inserir espaço entre anotações**, toque num intervalo vazio da folha,
ajuste a quantidade e confirme **Abrir espaço**. Traços, textos e imagens abaixo
do ponto descem juntos. Desfazer/refazer trata a operação como uma única edição.

Limites desta versão:

- Somente folhas de anotações, sem fundo PDF.
- Não atravessa objetos nem separa grupos. Não desloca camadas ocultas/bloqueadas.
- Usa o espaço disponível na folha. Se não couber, nada é alterado: aumente a
  altura pelo comando de tamanho da página e tente novamente.
- Páginas com tabelas, listas, cartões, links, comentários ou áudio vinculado
  não aceitam a operação nesta versão, para não separar esses recursos da escrita.

## 2. Biblioteca de trechos manuscritos

Selecione com o **laço**, escolha **Guardar seleção como trecho** e dê um nome.
Em **Biblioteca de trechos**, toque no item para inserir uma cópia na página atual.
A cópia fica selecionada e agrupada para mover com o laço; pode ser desagrupada
pelas ferramentas já existentes. Texto e traços continuam editáveis.
Trechos são reduzidos quando necessário. Se o texto ainda não couber (por
exemplo, por causa do espaçamento das linhas), o app avisa sem alterar a folha.

Cada cópia recebe identificadores próprios. Imagens, inclusive fórmulas, mantêm
suas referências. A biblioteca sincroniza pelo Back4App e as imagens pelo Drive.
Se alguma imagem ainda não estiver disponível localmente, a inserção aguarda o
download, sem criar um trecho incompleto. Apagar a página original não apaga uma
imagem ainda utilizada por um trecho salvo. Apagar o trecho não apaga as cópias.

## 3. Fórmulas matemáticas

Em **Inserir / editar fórmula**, use Fração, Raiz, Potência, Índice, Soma, Integral
ou digite uma expressão LaTeX. Troque as letras dos exemplos pelos seus valores.
Confira a prévia e confirme. Exemplo: `\frac{a}{b} + \sqrt{x^{2}}`.

A fórmula aparece como um objeto de imagem: use a ferramenta de imagem para
mover, redimensionar ou excluir. Selecione uma fórmula e abra novamente o mesmo
comando para editar sua expressão. Edição, duplicação, biblioteca e sincronização
preservam o código LaTeX. A imagem é gerada localmente e também aparece na
exportação PDF; não há serviço remoto nem interpretação automática da escrita.
O recorte manual de uma fórmula transforma o resultado em imagem comum.

Limites: até 2.000 caracteres; expressões grandes devem ser divididas. Fórmulas
inválidas não são inseridas. O renderizador é
[flutter_math_fork](https://pub.dev/packages/flutter_math_fork).

## 4. Comentários presos à página

Escolha **Adicionar comentário**, toque no ponto desejado e escreva a observação.
Um pequeno marcador fica na folha ou PDF. Toque nele para abrir, editar ou excluir.
**Comentários da página** também lista os itens (junto de links, cartões e áudios).

Os comentários sincronizam como registros independentes. Uma edição que ficou
aberta enquanto outro aparelho alterou o mesmo comentário não sobrescreve essa
alteração silenciosamente: feche e reabra. Os marcadores ficam presos à posição
na página, não ao texto reconhecido do PDF. Não aparecem na exportação PDF.

## 5. Lembretes de revisão — Android

Abra **Lembretes de revisão**, escolha **Novo lembrete**, data e horário e permita
as notificações quando solicitado. No calendário de estudos, o sino ao lado de
uma revisão abre o agendamento para aquela página.

Toque num lembrete da lista para reagendar; a lixeira cancela. A notificação abre
a página depois da autenticação e preserva o salvamento da página que estiver em
edição. Lembretes são locais deste aparelho e desta conta, não consomem Back4App
ou Drive e não são copiados para o Windows. Limite de 100 registros locais;
remova os já enviados quando não precisar deles.

O Android agenda os avisos mesmo com o aplicativo fechado, e os reagenda depois
de reiniciar o dispositivo ou atualizar o aplicativo. Usa alarmes aproximados,
sem permissão especial de alarme exato nem serviço permanente. Economia de
bateria, bloqueio de notificações e **Forçar parada** podem impedir/atrasar avisos.
Depois de forçar parada, abra o app novamente. Veja a documentação de
[alarmes do Android](https://developer.android.com/develop/background-work/services/alarms)
e de [permissão de notificações](https://developer.android.com/develop/ui/compose/notifications/notification-permission).

A saída da conta cancela os agendamentos ativos; eles voltam a ser agendados ao
entrar na mesma conta. Páginas removidas localmente ou após sincronização têm
seus lembretes cancelados. Uma exclusão feita em outro aparelho só pode ser
conhecida quando este Android sincronizar.

## 6. Widget da tela inicial — Android

Em **Widget da tela inicial**, escolha o caderno. Confirme a adição pelo Android;
se o launcher não oferecer essa janela, mantenha pressionada a tela inicial,
abra **Widgets** e arraste **InkSync · caderno rápido**.

- **Abrir caderno** leva ao caderno escolhido.
- **Nova página** cria uma anotação rápida na raiz desse caderno e abre o editor.

Todos os widgets desta instalação usam o mesmo caderno configurado. O widget
não permite desenhar diretamente na tela inicial. Alterar a configuração não
altera as páginas. Se o destino foi excluído ou pertence a outra conta, o app
pede que você configure novamente. A retomada de um mesmo pedido de criação
após interrupção não cria uma segunda página.

## Validação automatizada — 18/10/2026

- `flutter analyze --no-pub`: sem problemas.
- `flutter test --no-pub`: 352 testes aprovados, incluindo 24 dos novos recursos.
- Compilações Windows Release e Android Debug concluídas com a configuração
  local. Os arquivos em `dist/InkSync-Windows-x64-Latest` e
  `dist/InkSync-Android-Latest-debug.apk` foram atualizados e conferidos por SHA256.
- Os testes usam dados temporários; não alteram cadernos reais ou a nuvem.
- Notificações e widget ainda precisam de validação no tablet real. O APK não
  foi instalado automaticamente.

A compilação Android ainda emite avisos das dependências sobre acesso nativo
Java e compatibilidade futura de plugins com o Kotlin integrado ao Gradle.
Esses avisos não impediram a compilação atual; atualizar Flutter/Gradle exigirá
revalidar essas dependências.

## Verificação no aparelho

Além dos testes automatizados e da compilação, confira no tablet:

1. Inserir espaço, desfazer/refazer, fechar e abrir o app.
2. Guardar trecho com escrita e imagem, sincronizar e reutilizar no Windows.
3. Criar uma fórmula, editar, mover e exportar em PDF.
4. Criar/editar/excluir comentário nos dois aparelhos.
5. Programar aviso, fechar o app e abrir a página pela notificação. Conferir
   permissão negada, reinício do tablet, reagendamento e cancelamento.
6. Adicionar widget, abrir caderno e criar página com o app fechado e aberto.
   Testar também conta diferente e destino excluído.
