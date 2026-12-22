# Fit3 Pulse

Aplicativo iOS pessoal para conectar à Samsung Galaxy Fit3 e exibir a frequência cardíaca no iPhone.

## Comunicação com a Galaxy Fit3

O aplicativo usa duas camadas Bluetooth:

- **Samsung SAP sobre BLE**: handshake pelo serviço `1A1A`, canal de notificação e canal de escrita proprietários, negociação de MTU e sequência OOBE de configuração da pulseira.
- **Heart Rate Service**: depois de abrir a sessão Samsung, procura o serviço BLE `180D` e ativa notificações da característica `2A37` para receber BPM.

O protocolo SAP é fornecido pelo pacote [Fit3Kit](https://github.com/GokulArumugam/Fit3Bridge), fixado em um commit específico para tornar a compilação reproduzível. Consulte [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) e [LICENSE](LICENSE).

## Compilação sem Mac

O GitHub Actions compila o aplicativo em um runner macOS e publica o artefato `Fit3Pulse-IPA`. Se o GitHub cancelar uma execução antes de atribuir um runner, um workflow separado em Linux solicita novas tentativas automaticamente, limitado a cinco tentativas.

1. Abra a aba **Actions**.
2. Entre na execução mais recente de **Build Fit3 Pulse**.
3. Aguarde o resultado **Success**.
4. Baixe o artefato **Fit3Pulse-IPA**.

O IPA é gerado sem assinatura. A instalação no iPhone exige um instalador de sideload que assine o app com seu Apple ID. A assinatura gratuita normalmente expira após sete dias. A instalação e a conexão precisam ser verificadas no aparelho real.

## Primeiro teste

1. Deixe a Galaxy Fit3 próxima do iPhone e com Bluetooth ligado.
2. Ative a medição contínua de frequência cardíaca na pulseira.
3. Abra o Fit3 Pulse e toque em **CONECTAR**.
4. Aceite o pedido de pareamento do iOS, se aparecer.
5. Aguarde o handshake SAP, a configuração e a ativação do sensor.
6. O BPM aparecerá quando a pulseira enviar a primeira leitura.

Se a pulseira já estiver pareada com outro aplicativo, pode ser necessário encerrar essa conexão ou refazer o pareamento Bluetooth. Não redefina a pulseira antes de tentarmos o pareamento normal.

## Limitações conhecidas

- A primeira versão exige que o Fit3 Pulse permaneça aberto em primeiro plano para acompanhar os batimentos.
- A disponibilidade do serviço `180D/2A37` depende do firmware e do estado da pulseira. O handshake SAP agora é implementado, mas a leitura deve ser validada com a Galaxy Fit3 física.
- O app é experimental e não substitui equipamento médico.

## Tecnologias

SwiftUI, CoreBluetooth, Fit3Kit, Swift Package Manager, XcodeGen e GitHub Actions.
