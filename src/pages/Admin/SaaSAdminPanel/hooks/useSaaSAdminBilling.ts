import { formatDateBR } from '../../../../utils/date';
import { useState } from 'react';
import { supabase } from '../../../../lib/supabase';
import { logAudit } from '../../../../utils/audit';
import toast from 'react-hot-toast';
import { pagarFaturaExistente } from '../../../../utils/cobrancaCliente';

export const useSaaSAdminBilling = (user?: any) => {
  const [invoicesList, setInvoicesList] = useState<any[]>([]);
  const [invoicesLoading, setInvoicesLoading] = useState(true);
  const [isChargeModalOpen, setIsChargeModalOpen] = useState(false);
  const [selectedInvoice, setSelectedInvoice] = useState<any>(null);

  const fetchInvoices = async () => {
    try {
      setInvoicesLoading(true);
      const { data, error }: any = await supabase
        .from('saas_invoices')
        .select('*, tenants(id, nome)', { count: 'exact' })
        .order('created_at', { ascending: false });

      if (error) {
        throw error;
      }

      const mappedInvoices = (data || []).map((inv: any) => {
        const numAmount = Number(inv.amount) || 0;
        const gatewayRaw =
          inv.gateway ||
          (inv.payment_link?.includes('stripe')
            ? 'Stripe'
            : inv.payment_link?.includes('asaas')
              ? 'Asaas'
              : 'Manual');
        return {
          ...inv,
          plan: inv.plan_name || 'Plano Personalizado',
          price:
            numAmount === 0
              ? 'Grátis'
              : `R$ ${numAmount.toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`,
          gateway: gatewayRaw,
          due: inv.due_date ? formatDateBR(inv.due_date) : 'Sem data',
          tenants: inv.tenants
            ? {
                ...inv.tenants,
                name: inv.tenants.name || inv.tenants.nome || 'Tenant Sem Nome',
              }
            : { name: 'Tenant Sem Nome' },
        };
      });

      setInvoicesList(mappedInvoices);
    } catch (err) {
      console.error('Erro ao buscar Faturas SaaS:', err);
      setInvoicesList([]);
    } finally {
      setInvoicesLoading(false);
    }
  };

  // ─── Criar nova fatura manualmente ─────────────────────────────────────────
  const handleSaveCharge = async (formData: {
    tenant_id: string;
    plan_name: string;
    amount: number;
    due_date: string;
    gateway: string;
    boleto_url?: string;
    notes?: string;
  }) => {
    try {
      let cobrancaNaoGerada = false;
      if (formData.gateway === 'manual') {
        // Fallback for manual charges
        const { error } = await supabase.from('saas_invoices').insert([
          {
            tenant_id: formData.tenant_id,
            plan_name: formData.plan_name,
            amount: formData.amount,
            status: 'pendente',
            due_date: formData.due_date,
            gateway: 'manual',
            kind: 'manual',
            boleto_url: formData.boleto_url || null,
            notes: formData.notes || null,
            payment_link: formData.boleto_url || null,
          },
        ]);
        if (error) {
          throw error;
        }
      } else {
        // SAAS-07: a fatura é gravada UMA vez; o gateway (roteado por forma) gera a cobrança nela.
        // Se o gateway falhar, a fatura continua pendente e "Gerar novo link" tenta de novo — sem duplicar.
        const forma = formData.gateway as 'pix' | 'boleto' | 'cartao';
        const { data: criada, error: erroFatura } = await supabase
          .from('saas_invoices')
          .insert([
            {
              tenant_id: formData.tenant_id,
              plan_name: formData.plan_name,
              amount: formData.amount,
              status: 'pendente',
              due_date: formData.due_date,
              gateway: 'manual',
              kind: 'manual',
              forma,
              notes: formData.notes || null,
            },
          ])
          .select('id')
          .single();
        if (erroFatura) {
          throw erroFatura;
        }
        try {
          await pagarFaturaExistente(criada.id, forma);
        } catch (erroGateway: any) {
          toast.error(
            `Fatura criada, mas o gateway não gerou a cobrança: ${erroGateway.message} Use "Gerar novo link" para tentar de novo.`
          );
          cobrancaNaoGerada = true;
        }
      }

      await logAudit({
        direto: true,
        tenant_id: formData.tenant_id,
        user_id: user?.id,
        action: 'INVOICE_CREATED',
        entity: 'saas_invoices',
        description: `Fatura criada: ${formData.plan_name} via ${formData.gateway} — R$ ${formData.amount}`,
      });

      if (!cobrancaNaoGerada) {
        toast.success('Fatura criada com sucesso!');
      }
      setIsChargeModalOpen(false);
      await fetchInvoices();
    } catch (err: any) {
      console.error('Erro ao criar fatura:', err);
      toast.error(`Erro ao criar fatura: ${err.message}`);
    }
  };

  // ─── Marcar fatura como paga ────────────────────────────────────────────────
  const handleMarkPaid = async (invoice: any) => {
    try {
      // A baixa manual segue a MESMA regra do pagamento confirmado pelo gateway: aplica o plano pendente,
      // avança a validade e reativa a fazenda (antes só o status da fatura mudava).
      const { error } = await supabase.rpc('fn_saas_baixar_fatura_manual', {
        p_invoice_id: invoice.id,
      });

      if (error) {
        throw error;
      }

      // Upgrade e módulo extra mudam o valor da recorrência; só o webhook do gateway fazia esse ajuste.
      if (['upgrade', 'addon'].includes(invoice.kind)) {
        const { data: ajuste, error: erroAjuste } = await supabase.functions.invoke(
          'saas-sync-recorrencia',
          { body: { tenant_id: invoice.tenant_id } }
        );
        if (erroAjuste || ajuste?.error) {
          toast.error(
            'Baixa feita, mas o valor da recorrência no gateway não foi atualizado. Ajuste no painel do gateway.'
          );
        }
      }

      await fetchInvoices();

      await logAudit({
        direto: true,
        tenant_id: invoice.tenant_id,
        user_id: user?.id,
        action: 'INVOICE_PAID',
        entity: 'saas_invoices',
        entity_id: invoice.id,
        description: `Fatura #${invoice.invoice_number || invoice.id.substring(0, 8)} marcada como paga manualmente`,
      });

      toast.success('Fatura marcada como paga!');
    } catch (err: any) {
      console.error('Erro ao marcar fatura como paga:', err);
      toast.error(`Erro: ${err.message}`);
    }
  };

  // ─── Bloquear fatura / suspender tenant ────────────────────────────────────
  const handleBlockInvoice = async (invoice: any) => {
    try {
      // Suspende o cliente por inadimplência (SAAS-06). A fatura segue como está ("bloqueado" não é status
      // de fatura e o banco recusava): o pagamento dela é que reativa o cliente sozinho.
      // Só fatura de mensalidade (ou avulsa) JÁ vencida é inadimplência: a rotina diária reativa sozinha quem
      // não tem esse tipo de fatura em atraso, então suspensão por outro motivo tem de ficar como manual.
      const vencida = invoice.due_date && new Date(`${invoice.due_date}T23:59:59`) < new Date();
      const porInadimplencia =
        vencida &&
        ['assinatura', 'manual'].includes(invoice.kind) &&
        ['pendente', 'atrasado'].includes(invoice.status);
      const { error: tenantError } = await supabase.rpc('fn_saas_definir_status_tenant', {
        p_tenant: invoice.tenant_id,
        p_status: 'suspenso',
        p_motivo: porInadimplencia ? 'inadimplencia' : 'manual',
      });

      if (tenantError) {
        throw tenantError;
      }

      await logAudit({
        direto: true,
        tenant_id: invoice.tenant_id,
        user_id: user?.id,
        action: 'INVOICE_BLOCKED',
        entity: 'saas_invoices',
        entity_id: invoice.id,
        description: `Serviço suspenso por inadimplência. Fatura #${invoice.invoice_number || invoice.id.substring(0, 8)}`,
      });

      toast.success('Serviço suspenso.');
    } catch (err: any) {
      console.error('Erro ao bloquear fatura:', err);
      toast.error(`Erro ao bloquear: ${err.message}`);
    }
  };

  // ─── Reprocessar faturas pendentes/atrasadas ────────────────────────────────
  const handleReprocessFailures = async (
    setAuditLogsList: any,
    userId?: string,
    userEmail?: string
  ) => {
    const pendingInvoices = invoicesList.filter(
      (inv) => inv.status === 'pendente' || inv.status === 'atrasado'
    );
    const pendingCount = pendingInvoices.length;

    if (pendingCount === 0) {
      toast('Nenhuma fatura pendente encontrada.', { icon: 'ℹ️' });
      return;
    }

    try {
      // Atualiza status das atrasadas para pendente (reprocessamento)
      const overdueIds = pendingInvoices
        .filter((inv) => inv.status === 'atrasado')
        .map((inv) => inv.id);

      if (overdueIds.length > 0) {
        await supabase.from('saas_invoices').update({ status: 'pendente' }).in('id', overdueIds);
      }

      await logAudit({
        direto: true,
        tenant_id: '00000000-0000-0000-0000-000000000000',
        user_id: userId,
        action: 'BILLING_REPROCESS',
        entity: 'System',
        description: `Reprocessamento de ${pendingCount} faturas pendentes/atrasadas`,
      });

      const log = {
        id: `audit-${Date.now()}`,
        action: 'BILLING_REPROCESS_SUCCESS',
        tenant: 'System / Billing',
        admin: userEmail || 'Administrador',
        time: 'Agora mesmo',
        status: 'success',
        details: `${pendingCount} faturas reprocessadas com sucesso.`,
      };
      setAuditLogsList((prev: any[]) => [log, ...prev]);

      toast.success(`${pendingCount} faturas re-encaminhadas para reprocessamento.`);
      await fetchInvoices();
    } catch (err: any) {
      toast.error(`Erro no reprocessamento: ${err.message}`);
    }
  };

  // ─── Recobrança Individual (Gerar Novo Link) ────────────────────────────────
  const handleResendCharge = async (invoice: any) => {
    try {
      if (invoice.gateway === 'manual' && !invoice.forma) {
        toast.error(
          'Não é possível gerar novo link para cobranças manuais. Edite a fatura ou crie uma nova.'
        );
        return;
      }

      // Reabre a cobrança na MESMA fatura (mesmo Pix/boleto/link; fatura sem cobrança gera uma avulsa).
      await pagarFaturaExistente(invoice.id, invoice.forma ?? undefined);

      await logAudit({
        direto: true,
        tenant_id: invoice.tenant_id,
        user_id: user?.id,
        action: 'INVOICE_RESENT',
        entity: 'saas_invoices',
        description: `Novo link gerado via ${invoice.gateway} para a fatura R$ ${invoice.amount}`,
      });

      toast.success('Novo link de cobrança gerado com sucesso!');
      await fetchInvoices();
    } catch (err: any) {
      console.error('Erro ao re-enviar cobrança:', err);
      toast.error(`Erro ao gerar novo link: ${err.message}`);
    }
  };

  return {
    invoicesList,
    invoicesLoading,
    fetchInvoices,
    isChargeModalOpen,
    setIsChargeModalOpen,
    selectedInvoice,
    setSelectedInvoice,
    handleSaveCharge,
    handleMarkPaid,
    handleBlockInvoice,
    handleReprocessFailures,
    handleResendCharge,
  };
};
