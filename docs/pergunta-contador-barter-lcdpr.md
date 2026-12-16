# Pergunta ao contador: barter (troca) no LCDPR

Olá,

Estamos configurando o sistema Tauze para gerar o LCDPR e precisamos da sua orientação sobre **barter** (troca de produto por insumos, sem movimentação financeira).

**Exemplo:** o cliente entrega 500 sacas de soja e recebe, em troca, insumos no mesmo valor. Não há dinheiro entrando nem saindo da conta.

Perguntas:

1. No manual de preenchimento vigente do LCDPR, essa operação deve ser lançada? Ou, por não haver movimentação financeira, fica fora do livro?
2. Se deve ser lançada, **em que data** (entrega do produto, recebimento do insumo, outra)?
3. **Por qual valor** (valor de mercado do produto, valor da nota fiscal, valor do insumo recebido)?
4. Qual **natureza** (código de 2 dígitos) e em qual **conta** (a conta `999`, uma conta declarada ou outra)?
5. O tratamento muda se a troca for parcial (parte em troca, parte em dinheiro)?

**Situação atual do sistema:** por padrão o barter **não é lançado**. Existe uma opção, em Administração › Configuração fiscal, para lançá-lo como receita na data do recebimento. Ajustamos conforme a sua resposta.

Obrigado.

---

# Pergunta ao contador: crédito rural (financiamento) no LCDPR

Olá,

O Tauze agora separa, em cada parcela de crédito rural (custeio, investimento, CPR), o **juro** da **amortização do principal**, e registra a **liberação** do crédito na conta bancária. Precisamos saber como isso entra no livro caixa:

1. A **liberação do crédito** (dinheiro que entra na conta) deve ser lançada no LCDPR? Se sim, como receita, em qual natureza e com qual tipo de documento (contrato/cédula)?
2. Na **parcela paga**, entra só o **juro** (despesa) ou a parcela inteira? A **amortização do principal** fica fora do livro?
3. Se a liberação não é lançada e a amortização também não, o saldo das contas bancárias do arquivo (registro 0050/Q100) ainda fecha com o do banco?
4. Os **juros durante a carência** (pagos ou capitalizados) entram quando são pagos ou quando são apropriados?
5. Em **liquidação antecipada**, o valor pago acima do saldo devedor (juros negociados) é despesa na data do pagamento?
6. **Adiantamentos** (de clientes e a fornecedores): confirmar natureza e data, como já perguntado acima para o barter.

**Situação atual do sistema:** a liberação **não** é lançada; por padrão só o **juro** da parcela entra no livro (a amortização fica de fora), com o aviso de que está pendente do contador. Existe uma opção em Administração › Configuração fiscal › "Parcela de financiamento" para lançar a parcela inteira ou não lançar. Ajustamos conforme a sua resposta.

Obrigado.
