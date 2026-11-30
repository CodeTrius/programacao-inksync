# Escrita e sincronização — atualização de 01/11/2026

Correções para a lentidão da S Pen e a sensação de recarregamento da página:

- O traço em andamento tem uma camada de pintura própria, separada da tinta
  concluída. Os movimentos da caneta não reconstroem o editor inteiro.
- A camada respeita marca-texto, ordem de desenho e escrita ampliada. Borracha,
  laço, textos e imagens continuam atualizando a interface normalmente.
- Uma sincronização sem mudanças no conteúdo da página não recarrega o
  controlador nem apaga o histórico de desfazer. Datas de sincronização, por si
  só, não contam como mudanças visuais.
- Na rolagem contínua, a atualização em segundo plano não mostra a tela de
  carregamento. Páginas que não mudaram conservam seus controladores; alterações
  reais, inclusões e exclusões continuam sendo aplicadas.
- Se o usuário começar a escrever durante a leitura das páginas sincronizadas,
  essa atualização do editor é adiada para não substituir a edição em andamento.
- A mescla e a compactação do envio à nuvem executam em um isolate de trabalho.
  O formato dos dados e o intervalo de 10 segundos permanecem os mesmos.

## Versão para uso diário

Utilize o APK **Release**, compilado para execução otimizada, em vez do APK Debug.
A atualização é instalada com `adb install -r`, sem desinstalar ou limpar dados.
A assinatura local existente é mantida; isso não equivale à preparação de uma
versão assinada para publicação em loja.

A compilação Release inclui uma regra R8 para preservar os construtores sem
argumentos das implementações Room. Na primeira verificação no tablet, o R8
removeu `WorkDatabase_Impl.<init>()`, impedindo a inicialização do WorkManager.
A regra mantém as demais otimizações e segue a
[correção do AndroidX Room](https://android.googlesource.com/platform/frameworks/support/+/e4765e38e27a3f4d86188b996df97a52403dff46%5E%21/).
Os construtores dos `ComponentRegistrar` do ML Kit também são preservados:
eles são descobertos por reflexão a partir dos metadados do manifesto Android.
O relatório R8 confirmou a remoção desses construtores na versão que falhava
ao inicializar `RemoteModelManager`.

## Conferência no tablet

APK final: `dist/InkSync-Android-Latest-release.apk`, instalado por atualização
no Samsung SM-X610 em 01/11/2026. A abertura a frio foi confirmada, com a página
existente restaurada e sem erros de inicialização nos registros do processo.
A instalação foi conferida como Release (sem a flag `DEBUGGABLE`).

Validação automatizada: `flutter analyze --no-pub` sem problemas e
`flutter test --no-pub` com **357 testes aprovados**. Os cinco testes específicos
em `test/pen_performance_test.dart` verificam repintura isolada, atualização real
da nuvem, preservação do desfazer e transporte da mescla/compactação pelo isolate.

Escreva numa folha vazia e numa folha com bastante conteúdo. Mantenha o Wi-Fi
ligado por pelo menos 30 segundos; confira a continuidade da escrita, a posição
da folha e desfazer/refazer. Repita na rolagem contínua e sobre PDF. Teste também
o botão de borracha da S Pen e a escrita ampliada.

Os testes de código verificam o isolamento das repinturas e a preservação do
editor. A latência percebida com a caneta física precisa ser confirmada no tablet;
não há promessa de uma quantidade específica de milissegundos.
