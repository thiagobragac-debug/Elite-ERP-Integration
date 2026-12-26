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

Como o Tauze trata um financiamento rural (custeio, investimento, CPR), em 5 linhas:

1. **Liberação:** o dinheiro que o banco deposita é registrado como entrada na conta bancária (movimento de origem "Financiamento"). Hoje ela **não** vai para o LCDPR.
2. **Parcelas:** o contrato gera as parcelas em Contas a Pagar (SAC ou Price, mensal, trimestral, semestral ou anual), com carência opcional.
3. **Amortização x juros:** cada parcela guarda separados o **principal** (amortização) e o **juro**. Na carência, o juro é pago ou capitalizado, conforme o contrato.
4. **Resultado (DRE):** só o juro é despesa. A amortização não é despesa, porque o dinheiro já entrou na liberação.
5. **LCDPR:** ao pagar a parcela, o padrão provisório lança **só o juro**. A opção "parcela inteira" lança principal mais juro, e "não lançar" deixa a parcela fora do livro. A escolha fica em Administração › Configuração fiscal.

**Pergunta objetiva:** no LCDPR, a parcela paga de um financiamento rural entra **só pelo juro**, **pela parcela inteira (principal + juro)**, ou o principal entra de outra forma (por exemplo, a liberação como receita e a amortização como despesa)? Em qualquer caso, informe a natureza (código de 2 dígitos) e o tipo de documento (contrato/cédula).

Perguntas complementares:

1. A **liberação do crédito** deve ser lançada? Se sim, como receita, em qual natureza e documento?
2. Se não for lançada, o saldo bancário do arquivo (registro 0050/Q100) ainda fecha com o do banco?
3. Os **juros da carência** (pagos ou capitalizados) entram quando pagos ou quando apropriados?
4. Na **liquidação antecipada**, o valor pago acima do saldo devedor é despesa na data do pagamento?
5. **Adiantamentos** (de clientes e a fornecedores): confirmar natureza e data, como no barter acima.

**Situação atual do sistema:** liberação não lançada; só o juro da parcela entra no livro, com aviso de que está pendente do contador. Ajustamos conforme a sua resposta.

Obrigado.

---

# Pergunta ao contador: Funrural e retenções no LCDPR (FIN-02)

Olá,

Quando o produtor vende gado e o frigorífico retém o Funrural, o Tauze registra o título a receber já **líquido** (bruto + bonificações − descontos − Funrural). No LCDPR, o padrão do sistema é a receita pelo valor **bruto** e o Funrural retido como **despesa** (conta 999, com o CPF/CNPJ do comprador e o número da nota), seguindo a orientação da Receita (perguntas nº 29 e 30). Em Administração, Configuração fiscal, dá para trocar por "Só o valor líquido recebido".

Exemplo: venda de R$ 100.000, Funrural retido de R$ 1.500, recebido R$ 98.500.

Perguntas:

1. No LCDPR, a receita deve ser lançada pelo **valor bruto (R$ 100.000)**, com o Funrural retido lançado à parte como **despesa** (R$ 1.500)? É assim que o sistema faz hoje. Ou o senhor prefere pelo líquido recebido (R$ 98.500)?
2. Sendo bruto + despesa: o **participante** da despesa é o comprador (frigorífico), como o sistema faz hoje, ou a Receita? E a **natureza** (código de 2 dígitos) da contribuição retida está certa no livro que geramos?
3. As demais retenções que aparecem nas notas (SENAR, outras) seguem a mesma regra?
4. A data do lançamento é a da baixa (recebimento), como hoje?

**Situação atual do sistema:** os dois modos já existem em Administração › Configuração fiscal, no campo "Valor retido pelo comprador (Funrural)". O padrão é "Receita bruta e retenção como despesa". Trocamos conforme a sua resposta.

Obrigado.
