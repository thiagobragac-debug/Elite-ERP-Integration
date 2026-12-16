# Balanças e leitores homologados

**Situação atual: NENHUM aparelho foi validado em equipamento real.**

Os formatos de leitura (Tru-Test, Gallagher, Coimma, Digistar) foram escritos a partir de documentação
dos fabricantes e testados apenas com **amostras sintéticas** (`src/utils/scaleParsers.test.ts`).
Por isso a coluna "Homologado" abaixo está vazia para todas as marcas. Só marque depois do teste
descrito na próxima seção.

| Marca     | Modelos citados na documentação                            | Conexão                          | Homologado em aparelho real | Data / quem testou |
| --------- | ---------------------------------------------------------- | -------------------------------- | --------------------------- | ------------------ |
| Tru-Test  | S3, S5, XRS2, EziWeigh7, TW-3, TW-5                        | Bluetooth (Nordic UART) / serial | NÃO                         | —                  |
| Gallagher | W20, W30                                                   | Bluetooth (FFE0) / serial        | NÃO                         | —                  |
| Coimma    | (modelos não identificados)                                | Bluetooth / serial               | NÃO                         | —                  |
| Digistar  | modelos com Bluetooth "DST-"                               | Bluetooth / serial               | NÃO                         | —                  |
| Outro     | qualquer indicador que mande uma linha de texto com o peso | Bluetooth / serial               | NÃO                         | —                  |

Bastão leitor de brinco: tratado como teclado (digita o número no campo em foco). Também **não validado**
em aparelho real.

## Navegadores

Bluetooth e USB/serial pelo navegador só existem no **Chrome e no Edge**, em endereço seguro (https):

- Bluetooth: computador e Android.
- USB/serial: somente computador.
- Não funcionam: Firefox, Safari, iPhone e iPad.

## Como validar um aparelho

1. No computador (ou Android, para Bluetooth) abra Bovinocultura, Pesagem, **Configuração de Balança**.
2. Escolha a marca e o tipo de ligação, clique em Conectar e escolha o aparelho na lista do navegador.
3. Em **Diagnóstico da balança**, pese um animal (ou um peso conhecido). Confira se a linha aparece e se
   o "peso entendido" bate com o visor do indicador. Repita com pelo menos 3 pesos diferentes.
4. Confira que o peso só é lançado na pesagem quando estabiliza e que um animal não é lançado duas vezes.
5. Clique em **Copiar para o suporte** e guarde o texto: ele é a amostra real. Acrescente-a como caso de
   teste em `src/utils/scaleParsers.test.ts` (marcando como amostra real, com modelo e firmware).
6. Se o peso aparecer como "não entendido": use a marca **Outro**, informe separador, posição do peso e
   unidade; se funcionar, registre o formato e peça o ajuste do interpretador da marca.
7. Só então preencha a tabela acima (modelo, firmware, data, quem testou, tipo de ligação usada).

Para o desligamento do cabo/Bluetooth no meio da pesagem, teste também: desligue o indicador com a tela
aberta e confira o aviso e a reconexão.
