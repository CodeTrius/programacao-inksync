# InkSync

Caderno de anotações para Android e Windows, feito com uma única base Flutter,
salvamento local e sincronização entre aparelhos.

## Recursos de escrita

- desenho vetorial com mouse ou caneta ativa;
- espessura variável conforme a pressão;
- caneta, marca-texto e borracha por traço;
- seleção de cores e espessura;
- desfazer, refazer e limpar página;
- zoom e deslocamento por gestos no tablet e pelo mouse no Windows;
- rejeição inicial da palma: toques não desenham;
- salvamento automático local em JSON vetorial.

## Preparar as plataformas

As novas ferramentas Android (escrita ampliada, gestos de histórico, barra
reposicionável e conversão de manuscrito) estão descritas no
[guia de escrita no tablet](docs/android-writing-tools.md).

Abas, modelos personalizados, recortes reutilizáveis, links internos, cartões de
revisão e gravações com marcadores estão no [guia de estudo e organização](docs/workspace-tools.md).

Camadas, grupos persistentes, pesquisa manuscrita, OCR de imagens, revisão
programada e gerenciamento seguro de arquivos offline estão no
[guia de ferramentas avançadas](docs/advanced-workspace-tools.md).

Recuperação de abas/leitura, texto selecionável em PDFs, etiquetas, tabelas,
barra personalizável e diagnóstico de sincronização estão no
[guia de produtividade](docs/productivity-tools.md).

Sumário de PDF, resumo dos destaques, minimapa, listas de tarefas, recebimento
pelo Compartilhar do Android e modo noturno estão no
[guia de navegação e revisão](docs/reading-study-tools.md).

Calibração da S Pen, scanner com correção de perspectiva, guias de alinhamento,
índice personalizado, calendário de estudos e apresentação estão no
[guia de calibração e estudo](docs/creative-study-tools.md).

Espaço entre anotações, biblioteca de trechos manuscritos, fórmulas, comentários,
lembretes e widget Android estão no [guia de escrita e acesso rápido](docs/study-expansion.md).

As otimizações da escrita com caneta e das atualizações da página estão no
[guia de desempenho](docs/pen-performance.md). Para uso diário no Android,
prefira o APK Release ao Debug.

Com o Flutter instalado, execute na pasta `inksync`:

```powershell
flutter pub get
flutter analyze
flutter test
```

Para abrir a versão Windows:

```powershell
flutter run -d windows --dart-define-from-file=secrets/back4app.json
```

Para abrir no tablet Android, ative a depuração USB, conecte o aparelho e use:

```powershell
flutter devices
flutter run -d <id-do-tablet> --dart-define-from-file=secrets/back4app.json
```

Use o arquivo de configuração local já preparado. Não publique nem versione
credenciais de serviços. O projeto já contém as integrações nativas; não é
necessário recriar as pastas Android/Windows para executar o aplicativo.

## Dados e sincronização

As novas pontas, o pincel, os modelos visuais de papel e a organização da
biblioteca estão no [guia de canetas e interface](docs/appearance-and-interface.md).

Os documentos locais preservam os pontos, a pressão e as informações de cada
traço, além de texto e referências aos arquivos. Cadernos e registros de recursos
são sincronizados pelo Back4App; PDFs, imagens e áudio usam o Google Drive
conectado pelo usuário. Os dados continuam editáveis nos dois aparelhos.

Abas, posições de leitura, configuração da barra e preferências de download
permanecem locais a cada aparelho. Consulte os guias acima para os limites de cada
ferramenta e as verificações ainda necessárias nos dispositivos reais.
