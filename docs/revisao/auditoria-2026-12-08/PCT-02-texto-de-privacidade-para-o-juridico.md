# PCT-02 · Texto de privacidade: pontos para o jurídico

Data: 15/12/2026. Texto em vigor: `src/pages/Legal/PoliticaPrivacidade.tsx` (página `/privacidade`), com a lista de operadores em `src/lib/legal.ts`.
O código já faz o que o texto promete (encerramento da conta, exportação, guarda das faturas). O que falta é o jurídico confirmar as frases e os prazos abaixo. Nada aqui foi publicado nem alterado na página.

## 1. O que o sistema faz hoje (conferido no código e no banco)

| Tema                          | Comportamento real                                                                                                                                         | Onde                                                   |
| ----------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------ |
| Cancelar assinatura           | O acesso segue até o fim do período pago. Depois a conta fica só para consulta e exportação.                                                               | `saas-cancel-subscription`                             |
| Guarda depois do cancelamento | Os dados ficam por no mínimo 90 dias depois do fim do acesso (`dados_guardados_ate`).                                                                      | migration `20261222160000`                             |
| Exportação                    | Arquivo ZIP com uma planilha por tabela, link válido por 24 horas, disponível a qualquer momento, inclusive com a conta cancelada.                         | Edge `tenant-export`                                   |
| Encerrar a conta              | Só com a conta cancelada. O dono digita o nome da empresa. A exclusão fica agendada para 30 dias e ele pode desistir até lá.                               | `tenant_agendar_exclusao`, `tenant_cancelar_exclusao`  |
| Exclusão definitiva           | Apaga os dados da empresa e os logins que não pertencem a outra organização.                                                                               | `delete_tenant_definitivo`                             |
| Guarda fiscal                 | As faturas do cliente (valores, datas, situação, nome e CPF/CNPJ da empresa) vão para `saas_arquivo_fiscal` e não são apagadas. Prazo adotado: 5 anos.     | migration `20261222160000`                             |
| Dados de cobrança             | CPF/CNPJ, razão social, e-mail, endereço e celular de cobrança ficam em `tenants.settings.cobranca` e seguem para o gateway que cobra (Asaas ou Pagar.me). | `tenant_atualizar_dados_cobranca`, `saas-sync-cliente` |
| Cartão                        | O número do cartão é tokenizado no navegador pelo Pagar.me e não passa pelo nosso servidor.                                                                | `saas-pay-invoice`                                     |

## 2. Pontos que o jurídico precisa decidir ou confirmar

1. **Prazo de guarda de 5 anos das faturas.** Confirmar a base legal e o prazo (fiscal e de defesa em processo) e se o texto deve citar a norma.
2. **Prazo mínimo de 90 dias depois do cancelamento e o prazo de 30 dias para exclusão.** Confirmar se são adequados e se o aviso ao cliente precisa ser mais explícito (hoje o prazo aparece só na política e na tela de encerramento).
3. **Papel de cada parte.** A política diz que o Tauze é controlador dos dados da conta e operador dos dados lançados pelo cliente. Confirmar essa divisão e se o contrato de serviço precisa de cláusula de operador (art. 39 da LGPD).
4. **Operadores e transferência internacional.** A tabela lista Supabase, Sentry, PostHog e "Stripe, Asaas e Pagar.me". Confirmar:
   - se o Stripe ainda deve constar (o fluxo atual usa Asaas para Pix e boleto e Pagar.me para cartão);
   - o texto de transferência internacional e as salvaguardas citadas ("previstas na LGPD");
   - se cada operador tem contrato de tratamento de dados assinado.
5. **Celular de cobrança.** Agora o cliente informa um celular com DDD, e na falta dele usamos o telefone da matriz. Ele vai ao Asaas porque o gateway exige celular válido para estornar. Incluir "telefone" na lista de dados da seção 2 da política e conferir a base legal (execução do contrato).
6. **Análise de uso e erros (PostHog e Sentry).** Confirmar o texto sobre consentimento, o respeito ao "Do Not Track" e a possibilidade de desativar no Perfil.
7. **Canal do titular / encarregado.** A página só mostra o e-mail se a variável `VITE_PRIVACY_EMAIL` estiver definida no ambiente. Falta definir o e-mail oficial e o nome do encarregado. Sem isso a página mostra "canal ainda não configurado".
8. **Incidentes.** O texto promete comunicar a ANPD e os titulares "nos prazos da regulamentação". Confirmar se quer citar o prazo (hoje não cita).
9. **Dados de menores e de terceiros.** O cliente lança dados de funcionários e parceiros. Confirmar se o termo de uso deve responsabilizar o cliente pela base legal desses lançamentos.

## 3. Texto proposto para revisão (não publicado)

Ajustes pequenos que dependem das respostas acima. Marcado com `[ ]` o que o jurídico precisa confirmar.

- Seção 2, item "Empresa": acrescentar "telefone de contato para cobrança".
- Seção 5: `[ ]` retirar o Stripe da linha de cobrança se ele não for mais usado.
- Seção 6, parágrafo "O que a lei nos obriga a guardar": manter "em regra, 5 anos" `[ ]` e citar a norma que o jurídico indicar.
- Seção 7: preencher o e-mail e o nome do encarregado `[ ]`.
- Seção 8: `[ ]` incluir o prazo de comunicação de incidente, se desejado.

## 4. Depois da revisão

Quem publica: ajustar `PoliticaPrivacidade.tsx` e `legal.ts`, definir `VITE_PRIVACY_EMAIL` no ambiente de produção e registrar a versão do texto com data. Não depende do banco.
