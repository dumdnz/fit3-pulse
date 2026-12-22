# Fit3 Pulse

Aplicativo iOS simples para receber e exibir em tempo real a frequência cardíaca da Samsung Galaxy Fit3.

## O que faz

- Busca a pulseira por Bluetooth Low Energy.
- Conecta ao serviço padrão Heart Rate (UUID `180D`).
- Recebe notificações da característica Heart Rate Measurement (`2A37`).
- Exibe o BPM em uma tela preta e branca.

## Requisito da pulseira

Na Galaxy Fit3, configure a medição de frequência cardíaca como **Contínua**. A leitura padrão BLE disponibiliza os valores que a pulseira está transmitindo; o aplicativo não inicia uma medição manual pelo protocolo Samsung.

## Compilação

Cada push na branch `main` executa o GitHub Actions em um runner macOS e gera o arquivo `Fit3Pulse.ipa` como artefato. Não é necessário ter Mac ou Windows para compilar.

1. Abra a aba **Actions** deste repositório.
2. Entre na execução mais recente de **Build Fit3 Pulse**.
3. Baixe o artefato **Fit3Pulse-IPA**.

O IPA é compilado sem assinatura. Para instalar no iPhone, será necessário usar um instalador de sideload que assine o aplicativo com seu Apple ID. A assinatura gratuita normalmente precisa ser renovada a cada 7 dias. A etapa de instalação deve ser validada no próprio iPhone antes de considerar o aplicativo pronto.

## Limitações da primeira versão

- O iPhone precisa manter o app em primeiro plano para esta primeira versão.
- A busca filtra dispositivos cujo nome anunciado contenha “Fit3” ou “Galaxy”.
- A leitura depende de a pulseira estar transmitindo dados de frequência cardíaca.
- Não substitui equipamento médico.

## Tecnologias

SwiftUI, CoreBluetooth, XcodeGen e GitHub Actions.
