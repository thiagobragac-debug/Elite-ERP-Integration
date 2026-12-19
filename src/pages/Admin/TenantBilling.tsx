import React, { useState, useEffect, useRef } from 'react';
import { useSearchParams } from 'react-router-dom';
import { createPortal } from 'react-dom';
import {
  DollarSign,
  TrendingUp,
  Check,
  LayoutGrid,
  ShieldCheck,
  CreditCard,
  History,
  Users,
  HardDrive,
  Activity,
  MapPin,
  Clock,
  Search,
  Filter,
  X,
  Receipt,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { supabase } from '../../lib/supabase';
import { bytesParaGb, formatarBytes } from '../../utils/armazenamento';
import { CartaoDeUso } from './components/CartaoDeUso';
import { useTenant } from '../../contexts/TenantContext';
import { DadosDeCobrancaCard } from './components/DadosDeCobrancaCard';
import { EncerramentoDaContaCard } from './components/EncerramentoDaContaCard';
import { UsoDoEstoqueCard } from './components/UsoDoEstoqueCard';
import { UsoDaFrotaCard } from './components/UsoDaFrotaCard';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { isValidUUID } from '../../utils/validation';
import { BillingFilterModal } from './components/BillingFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { LoadingSkeleton } from '../../components/Feedback/LoadingSkeleton';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePersistentState } from '../../hooks/usePersistentState';
import { InvoiceReceiptModal } from './components/InvoiceReceiptModal';

import { EmbeddedCheckoutModal } from './components/EmbeddedCheckoutModal';
import { EscolherFormaPagamentoModal } from './components/EscolherFormaPagamentoModal';
import {
  confirmarAddon,
  confirmarTrocaDePlano,
  ErroTrocaDePlano,
  faturaTemCobrancaNoGateway,
  pagarFaturaExistente,
  simularAddon,
  simularTrocaDePlano,
  type FormaPagamento,
} from '../../utils/cobrancaCliente';
import {
  situacaoDoAddon,
  textoDoAddon,
  type AcaoAddon,
  type SimulacaoAddon,
} from '../../utils/addons';
import { nomeExibidoDoPlano } from '../../utils/nomePlano';
import { dataCurta, limitesDoPlano, type SimulacaoTroca } from '../../utils/trocaDePlano';
import { ConfirmarAlteracaoModal } from './components/ConfirmarAlteracaoModal';
import { AcoesDoAddon } from './components/AcoesDoAddon';
import { SAAS_MODULES } from '../../config/saasModules';
import { mensagemAmigavel } from '../../utils/erros';
import { situacaoDaAssinatura } from '../../utils/situacaoAssinatura';
import { useAtrasoDaAssinatura } from '../../hooks/useAtrasoDaAssinatura';

const corDoTom = (tom: 'ok' | 'aviso' | 'erro') =>
  tom === 'ok' ? '#10b981' : tom === 'aviso' ? '#f59e0b' : '#ef4444';

export const TenantBilling: React.FC = () => {
  const { tenant } = useTenant();
  const [plans, setPlans] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [invoices, setInvoices] = useState<any[]>([]);
  const [invoicesLoading, setInvoicesLoading] = useState(true);
  const [isFilterOpen, setIsFilterOpen] = useState(false);
  const [selectedInvoice, setSelectedInvoice] = useState<any>(null);
  const [isReceiptOpen, setIsReceiptOpen] = useState(false);
  // SAAS-14: sem CPF/CNPJ o gateway recusa a cobrança; pedimos o documento antes de abrir o pagamento.
  const [documentoOk, setDocumentoOk] = useState<boolean | null>(null);
  const [sinalDadosCobranca, setSinalDadosCobranca] = useState(0);

  // Embedded Checkout State
  const [isEmbeddedCheckoutOpen, setIsEmbeddedCheckoutOpen] = useState(false);
  const [transparentData, setTransparentData] = useState<any>(null);
  const [checkoutAmount, setCheckoutAmount] = useState(0);
  const [checkoutFaturaId, setCheckoutFaturaId] = useState<string | null>(null);
  const [recarregar, setRecarregar] = useState(0);
  // Escolha da forma de pagamento (troca de plano ou fatura lançada à mão)
  const [planoEscolhido, setPlanoEscolhido] = useState<any>(null);
  const [faturaEscolhida, setFaturaEscolhida] = useState<any>(null);
  const [gerandoCobranca, setGerandoCobranca] = useState(false);
  // SAAS-09: confirmação da troca (valor, data de vigência e o que passa do limite) antes de cobrar ou agendar
  const [planoAlvo, setPlanoAlvo] = useState<any>(null);
  const [simulacao, setSimulacao] = useState<SimulacaoTroca | null>(null);
  const [erroSimulacao, setErroSimulacao] = useState<string | null>(null);
  const [confirmandoTroca, setConfirmandoTroca] = useState(false);
  // Cupom de desconto (início de ciclo): o que está digitado e o que valeu na última simulação
  const [cupom, setCupom] = useState('');
  const [cupomAplicado, setCupomAplicado] = useState('');
  // SAAS-08: módulo extra em confirmação (contratar ou cancelar) e a fatura em aberto de cada contratação pendente
  const [addonAlvo, setAddonAlvo] = useState<{ addon: any; acao: AcaoAddon } | null>(null);
  const [simAddon, setSimAddon] = useState<SimulacaoAddon | null>(null);
  const [erroAddon, setErroAddon] = useState<string | null>(null);
  const [confirmandoAddon, setConfirmandoAddon] = useState(false);
  const [addonEscolhido, setAddonEscolhido] = useState<any>(null);
  const [ocupadoAddon, setOcupadoAddon] = useState(false);
  const [faturasAddon, setFaturasAddon] = useState<any[]>([]);
  const simAddonSeq = useRef(0);
  // Plano e troca agendada lidos do servidor (o contexto só recarrega no login)
  const [cicloTenant, setCicloTenant] = useState<{
    plano: string | null;
    plano_pendente: string | null;
    settings: Record<string, unknown> | null;
    status: string | null;
    valid_until: string | null;
  } | null>(null);
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    planType: 'all',
    dateStart: '',
    dateEnd: '',
  });

  // Server-side pagination
  const [page, setPage] = useState(1);
  const [pageSize] = useState(10);
  const [totalCount, setTotalCount] = useState(0);

  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'plan' | 'addons' | 'invoices') || 'plan';
  const [addons, setAddons] = useState<any[]>([]);
  const [tenantAddons, setTenantAddons] = useState<any[]>([]);

  const [searchQuery, setSearchQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };

  const [isChangingPlan, setIsChangingPlan] = useState(false);
  const planoAtualNome = String(cicloTenant?.plano ?? tenant?.plano ?? 'free');
  // Troca agendada (downgrade): plano e data vêm das chaves próprias de settings; plano_pendente é só "upgrade aguardando pagamento"
  const trocaAgendadaPara = cicloTenant?.settings?.troca_plano_para
    ? String(cicloTenant.settings.troca_plano_para)
    : null;
  const trocaAgendadaEm =
    trocaAgendadaPara && cicloTenant?.settings?.troca_plano_em
      ? String(cicloTenant.settings.troca_plano_em)
      : null;
  // só vale a resposta da última simulação pedida (cliques seguidos em planos diferentes)
  const simulacaoSeq = useRef(0);

  const atrasoDias = useAtrasoDaAssinatura(tenant?.id as string | undefined, !!tenant?.id);
  const situacao = situacaoDaAssinatura({
    plano: (cicloTenant?.plano ?? tenant?.plano) as string | null,
    status: cicloTenant?.status ?? tenant?.status,
    trialEndsAt: (tenant?.trial_ends_at as string | null | undefined) ?? null,
    validoAte: ((tenant?.settings?.current_period_end as string | undefined) ??
      cicloTenant?.valid_until ??
      null) as string | null,
    acessoAte: cicloTenant?.settings?.acesso_ate ? String(cicloTenant.settings.acesso_ate) : null,
    diasEmAtraso: atrasoDias,
  });
  const [erroCarga, setErroCarga] = useState<string | null>(null);
  const [billingStats, setBillingStats] = useState({
    usersCount: 0,
    usersLimit: 0,
    /** null = não foi possível medir */
    storageBytes: 0 as number | null,
    storageLimit: 0,
    daysLeft: null as number | null,
    activeModules: '0/8',
    /** null = não foi possível contar */
    animalsCount: 0 as number | null,
    animalsLimit: 0,
    farmsCount: 0,
    farmsLimit: 0,
  });

  // SAAS-07: reabre o pagamento da MESMA fatura (não cria outra). Fatura lançada à mão, sem cobrança no gateway,
  // pergunta antes a forma de pagamento.
  // Nenhum pagamento leva o cliente para outro site: Pix/boleto e o formulário de cartão abrem no modal.
  const pedirDocumento = (): boolean => {
    if (documentoOk !== false) {
      return true;
    }
    toast.error('Informe o CPF ou CNPJ para emitir a cobrança.');
    setSinalDadosCobranca((n) => n + 1);
    setTimeout(
      () => document.getElementById('dados-de-cobranca')?.scrollIntoView({ behavior: 'smooth' }),
      50
    );
    return false;
  };

  const handlePayInvoice = async (item: any) => {
    if (!faturaTemCobrancaNoGateway(item) && !pedirDocumento()) {
      return;
    }
    // Cartão ainda não pago: reabre o formulário. Sem cobrança no gateway e sem forma definida: pergunta a forma.
    if (!faturaTemCobrancaNoGateway(item) && item.forma !== 'cartao') {
      setFaturaEscolhida(item);
      return;
    }
    setGerandoCobranca(true);
    try {
      const { dados } = await pagarFaturaExistente(item.id);
      setTransparentData(dados);
      setCheckoutFaturaId(item.id);
      setCheckoutAmount(Number(item.amount));
      setIsEmbeddedCheckoutOpen(true);
    } catch (err: any) {
      toast.error(mensagemAmigavel(err, 'Não foi possível abrir o pagamento.'));
    } finally {
      setGerandoCobranca(false);
    }
  };

  // SAAS-01: pedir a troca só gera a cobrança. O plano muda quando o pagamento é confirmado.
  const handleUpgradePlan = async (plan: any) => {
    if (!tenant?.id) {
      return;
    }
    setPlanoAlvo(plan);
    setSimulacao(null);
    setErroSimulacao(null);
    setCupom('');
    setCupomAplicado('');
    setConfirmandoTroca(true);
    const minha = ++simulacaoSeq.current;
    try {
      const s = await simularTrocaDePlano(tenant.id, plan.id);
      if (minha === simulacaoSeq.current) {
        setSimulacao(s);
      }
    } catch (err: any) {
      if (minha === simulacaoSeq.current) {
        setErroSimulacao(mensagemAmigavel(err, 'Não foi possível calcular a troca de plano.'));
      }
    }
  };

  // Refaz a simulação com o cupom digitado (o banco diz se vale, quanto desconta ou por que não vale).
  const aplicarCupom = async () => {
    if (!tenant?.id || !planoAlvo) {
      return;
    }
    const codigo = cupom.trim();
    const minha = ++simulacaoSeq.current;
    setIsChangingPlan(true);
    try {
      const s = await simularTrocaDePlano(tenant.id, planoAlvo.id, codigo);
      if (minha === simulacaoSeq.current) {
        setSimulacao(s);
        setCupomAplicado(codigo);
      }
    } catch (err: any) {
      if (minha === simulacaoSeq.current) {
        setErroSimulacao(mensagemAmigavel(err, 'Não foi possível aplicar o cupom.'));
      }
    } finally {
      setIsChangingPlan(false);
    }
  };

  const fecharTroca = () => {
    simulacaoSeq.current++;
    setCupom('');
    setCupomAplicado('');
    setConfirmandoTroca(false);
    setPlanoAlvo(null);
    setSimulacao(null);
    setErroSimulacao(null);
  };

  // Upgrade e início de ciclo seguem para a escolha da forma de pagamento; downgrade só agenda (sem cobrança).
  const aoConfirmarTroca = async () => {
    if (!tenant?.id || !planoAlvo || !simulacao) {
      return;
    }
    if (simulacao.tipo === 'upgrade' || simulacao.tipo === 'inicio') {
      if (!pedirDocumento()) {
        fecharTroca();
        return;
      }
      setConfirmandoTroca(false);
      setPlanoEscolhido(planoAlvo);
      return;
    }
    setIsChangingPlan(true);
    try {
      const r = await confirmarTrocaDePlano(tenant.id, planoAlvo.id, undefined, cupomAplicado);
      toast.success(r.mensagem || 'Pronto.');
      fecharTroca();
      setRecarregar((n) => n + 1);
    } catch (err: any) {
      if (err instanceof ErroTrocaDePlano && err.excedentes.length > 0) {
        // o uso mudou entre a simulação e a confirmação: mostra a lista de novo
        setSimulacao({ ...simulacao, excedentes: err.excedentes });
      } else {
        setErroSimulacao(mensagemAmigavel(err, 'Não foi possível concluir a troca.'));
        setSimulacao(null);
      }
    } finally {
      setIsChangingPlan(false);
    }
  };

  // SAAS-08: contratar ou cancelar módulo extra. Primeiro a confirmação (valor proporcional, vigência, o que passa do
  // limite); contratar segue para a forma de pagamento e o módulo só vale quando o pagamento for confirmado.
  const abrirAddon = async (addon: any, acao: AcaoAddon) => {
    if (!tenant?.id) {
      return;
    }
    setAddonAlvo({ addon, acao });
    setSimAddon(null);
    setErroAddon(null);
    setConfirmandoAddon(true);
    const minha = ++simAddonSeq.current;
    try {
      const s = await simularAddon(tenant.id, addon.id, acao);
      if (minha === simAddonSeq.current) {
        setSimAddon(s);
      }
    } catch (err: any) {
      if (minha === simAddonSeq.current) {
        setErroAddon(mensagemAmigavel(err, 'Não foi possível calcular agora.'));
      }
    }
  };

  const fecharAddon = () => {
    simAddonSeq.current++;
    setConfirmandoAddon(false);
    setAddonAlvo(null);
    setSimAddon(null);
    setErroAddon(null);
    setAddonEscolhido(null);
  };

  const aoConfirmarAddon = async () => {
    if (!tenant?.id || !addonAlvo || !simAddon) {
      return;
    }
    if (addonAlvo.acao === 'add' && simAddon.tipo === 'contratar') {
      if (!pedirDocumento()) {
        fecharAddon();
        return;
      }
      setConfirmandoAddon(false);
      setAddonEscolhido(addonAlvo.addon);
      return;
    }
    setOcupadoAddon(true);
    try {
      const r = await confirmarAddon(tenant.id, addonAlvo.addon.id, addonAlvo.acao);
      toast.success(r.mensagem || 'Pronto.');
      fecharAddon();
      setRecarregar((n) => n + 1);
    } catch (err: any) {
      setErroAddon(mensagemAmigavel(err, 'Não foi possível concluir agora.'));
      setSimAddon(null);
    } finally {
      setOcupadoAddon(false);
    }
  };

  const confirmarForma = async (forma: FormaPagamento) => {
    if (!tenant?.id) {
      return;
    }
    setGerandoCobranca(true);
    setIsChangingPlan(true);
    try {
      if (addonEscolhido) {
        const r = await confirmarAddon(tenant.id, addonEscolhido.id, 'add', forma);
        if (!r.dados) {
          throw new Error('A cobrança não foi gerada. Tente de novo.');
        }
        setTransparentData(r.dados);
        setCheckoutFaturaId(r.faturaId);
        setCheckoutAmount(Number(simAddon?.valor_agora ?? addonEscolhido.price));
        fecharAddon();
        setIsEmbeddedCheckoutOpen(true);
        setRecarregar((n) => n + 1);
        return;
      }
      const alvoFatura = faturaEscolhida;
      const alvoPlano = planoEscolhido;
      let dados;
      let faturaId: string | null;
      if (alvoFatura) {
        ({ dados } = await pagarFaturaExistente(alvoFatura.id, forma));
        faturaId = alvoFatura.id;
      } else {
        const r = await confirmarTrocaDePlano(tenant.id, alvoPlano.id, forma, cupomAplicado);
        if (!r.dados) {
          throw new Error('A cobrança não foi gerada. Tente de novo.');
        }
        dados = r.dados;
        faturaId = r.faturaId;
      }
      setTransparentData(dados);
      setCheckoutFaturaId(faturaId);
      setCheckoutAmount(
        Number(alvoFatura ? alvoFatura.amount : (simulacao?.valor_agora ?? alvoPlano.price))
      );
      setPlanoEscolhido(null);
      setFaturaEscolhida(null);
      setSimulacao(null);
      setPlanoAlvo(null);
      setIsEmbeddedCheckoutOpen(true);
    } catch (err: any) {
      console.error(err);
      toast.error(mensagemAmigavel(err, 'Não foi possível gerar a cobrança.'));
    } finally {
      setGerandoCobranca(false);
      setIsChangingPlan(false);
    }
  };

  useEffect(() => {
    const fetchBillingData = async () => {
      if (!tenant?.id || !isValidUUID(tenant.id)) {
        setLoading(false);
        setInvoicesLoading(false);
        return;
      }

      setLoading(true);
      setInvoicesLoading(true);

      try {
        const result: any = await (async () => {
          const from = (page - 1) * pageSize;
          const to = from + pageSize - 1;

          const { data: plansData, error: plansError } = await supabase
            .from('saas_plans')
            .select('*')
            .limit(500)
            .order('price', { ascending: true });

          let invoicesData = [];
          let count = 0;
          if (tenant?.id) {
            let query = supabase
              .from('saas_invoices')
              .select('*', { count: 'exact' })
              .eq('tenant_id', tenant.id)
              .order('due_date', { ascending: false })
              .range(from, to);

            if (searchQuery) {
              query = query.ilike('plan_name', `%${searchQuery}%`);
            }

            if (statusFilter !== 'all') {
              query = query.eq('status', statusFilter);
            }

            if (filterValues.status !== 'all') {
              query = query.eq('status', filterValues.status);
            }

            if (filterValues.planType === 'low') {
              query = query.lte('amount', 500);
            } else if (filterValues.planType === 'medium') {
              query = query.gt('amount', 500).lte('amount', 2000);
            } else if (filterValues.planType === 'high') {
              query = query.gt('amount', 2000);
            }

            if (filterValues.dateStart) {
              query = query.gte('due_date', filterValues.dateStart);
            }
            if (filterValues.dateEnd) {
              query = query.lte('due_date', filterValues.dateEnd);
            }

            const { data: invData, count: invCount } = await query;
            invoicesData = invData || [];
            count = invCount || 0;
          }

          if (plansError) {
            throw plansError;
          }
          return { plansData, invoicesData, count };
        })();
        const { plansData, invoicesData, count } = result;
        setErroCarga(null);

        if (plansData) {
          setPlans(plansData);
        }
        if (invoicesData) {
          setInvoices(invoicesData);
          setTotalCount(count);
        }

        // Addons fetching
        const { data: addonsData } = await supabase
          .from('saas_addons')
          .select('*')
          .eq('is_active', true)
          .order('price', { ascending: true });
        if (addonsData) {
          setAddons(addonsData);
        }

        const { data: cicloData } = await supabase
          .from('tenants')
          .select('plano, plano_pendente, settings, status, valid_until')
          .eq('id', tenant.id)
          .maybeSingle();
        let validadeDoServidor: string | null = null;
        if (cicloData) {
          setCicloTenant(cicloData as any);
          validadeDoServidor = (cicloData as any).valid_until ?? null;
        }

        const { data: tenantAddonsData } = await supabase
          .from('saas_tenant_addons')
          .select('*, addon:saas_addons(*)')
          .eq('tenant_id', tenant.id);
        if (tenantAddonsData) {
          setTenantAddons(tenantAddonsData);
        }

        // Contratação aguardando pagamento: a fatura em aberto para "Pagar agora"
        const { data: faturasAddonData } = await supabase
          .from('saas_invoices')
          .select(
            'id, amount, plan_name, forma, gateway, gateway_payment_ids, status, due_date, paid_at, invoice_number, payment_link, discount_amount, kind, target_addon_id'
          )
          .eq('tenant_id', tenant.id)
          .eq('kind', 'addon')
          .in('status', ['pendente', 'atrasado']);
        setFaturasAddon(faturasAddonData ?? []);

        // Live stats calculations
        const { count: usersCount } = await supabase
          .from('profiles_view')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenant.id);

        const uCount = usersCount || 0;
        const currentPlanObj = plansData?.find((p: any) => p.name === tenant.plano);

        // Use os limites consolidados que já incluem Add-ons calculados no TenantContext
        const uLimit = tenant?.plan_details?.users_limit || currentPlanObj?.users_limit || 0;
        const sLimit = tenant?.plan_details?.storage_limit || currentPlanObj?.storage_gb || 0;
        const aLimit = tenant?.plan_details?.animals_limit || currentPlanObj?.animals_limit || 0;
        const fLimit = currentPlanObj?.farms_limit || 0;
        // Mesma regra do limite no servidor (fn_animais_no_rebanho), que o usuário logado não pode chamar:
        // pela RPC o cartão mostrava sempre 0 e o aviso de 90% nunca aparecia.
        const { count: animaisUsados, error: erroAnimais } = await supabase
          .from('animais')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenant.id)
          .is('deleted_at', null)
          .or(
            'status.is.null,status.not.in.(VENDIDO,ABATIDO,MORTO,DESCARTADO,EXTRAVIADO,TRANSFERIDO,EXCLUIDO)'
          );
        if (erroAnimais) {
          console.error('TenantBilling: animais não contados:', erroAnimais);
        }
        const { count: fazendasUsadas } = await supabase
          .from('fazendas')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenant.id);

        // Arquivos do cliente no Storage (anexos, documentos da frota, exportações), medidos no servidor
        const { data: bytesMedidos, error: erroStorage } = await supabase.rpc(
          'get_tenant_storage_usage',
          { p_tenant_id: tenant.id }
        );
        if (erroStorage) {
          console.error('TenantBilling: armazenamento não medido:', erroStorage);
        }
        const storageBytes = erroStorage ? null : Number(bytesMedidos) || 0;

        // Calculate days left from settings
        let days: number | null = null;
        const periodEnd =
          tenant.settings?.current_period_end ||
          tenant.settings?.stripe_current_period_end ||
          validadeDoServidor;
        if (periodEnd) {
          const diffTime = new Date(periodEnd as string).getTime() - Date.now();
          days = Math.max(0, Math.ceil(diffTime / (1000 * 60 * 60 * 24)));
        } else {
          const pendingInvoice = (invoicesData || []).find((inv: any) => inv.status !== 'pago');
          if (pendingInvoice && pendingInvoice.due_date) {
            const diffTime = new Date(pendingInvoice.due_date).getTime() - Date.now();
            days = Math.max(0, Math.ceil(diffTime / (1000 * 60 * 60 * 24)));
          }
        }

        // Calculate active modules
        const tenantModules = Array.isArray(tenant.plan_details?.modules)
          ? tenant.plan_details.modules
          : [];
        // LIVE-42: conta só módulos que existem no catálogo (antes aparecia "11 de 10").
        const idsDoCatalogo = new Set(SAAS_MODULES.map((m) => m.id));
        const mainModulesCount = new Set(
          tenantModules.filter((m: string) => !m.includes(':') && idsDoCatalogo.has(m))
        ).size;
        const totalModules = SAAS_MODULES.length;

        setBillingStats({
          usersCount: uCount,
          usersLimit: uLimit,
          storageBytes,
          storageLimit: sLimit,
          daysLeft: days,
          activeModules: `${mainModulesCount}/${totalModules}`,
          animalsCount: erroAnimais ? null : (animaisUsados ?? 0),
          animalsLimit: aLimit,
          farmsCount: fazendasUsadas || 0,
          farmsLimit: fLimit,
        });
      } catch (err) {
        console.error('TenantBilling: Error fetching billing data from database:', err);
        setErroCarga(mensagemAmigavel(err, 'Não foi possível carregar planos e faturas.'));
        setPlans([]);
        setInvoices([]);
        setTotalCount(0);
        setBillingStats({
          usersCount: 0,
          usersLimit: 0,
          storageBytes: null,
          storageLimit: 0,
          daysLeft: null,
          activeModules: '0/8',
          animalsCount: null,
          animalsLimit: 0,
          farmsCount: 0,
          farmsLimit: 0,
        });
      } finally {
        setLoading(false);
        setInvoicesLoading(false);
      }
    };
    fetchBillingData();
  }, [tenant?.id, page, searchQuery, statusFilter, filterValues, recarregar]);

  const invoiceColumns = [
    {
      header: 'Fatura / Descrição',
      accessor: (item: any) => (
        <div style={{ display: 'flex', alignItems: 'center', gap: '12px', minWidth: '220px' }}>
          <div
            style={{
              background: 'hsl(var(--bg-main))',
              width: '36px',
              height: '36px',
              borderRadius: '10px',
              border: '1px solid #f1f5f9',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              color: '#94a3b8',
            }}
          >
            <CreditCard size={18} />
          </div>
          <span
            style={{
              fontWeight: 800,
              color: 'hsl(var(--text-main))',
              fontSize: '13px',
              textTransform: 'uppercase',
            }}
          >
            Fatura - {item.plan_name}
          </span>
        </div>
      ),
    },
    {
      header: 'Vencimento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column' }}>
          <span style={{ fontWeight: 800, color: '#0f172a', fontSize: '12px' }}>
            {new Date(item.due_date).toLocaleDateString('pt-BR')}
          </span>
          {item.paid_at && (
            <span style={{ fontSize: '10px', color: '#10b981', fontWeight: 600 }}>
              Pago em: {new Date(item.paid_at).toLocaleDateString('pt-BR')}
            </span>
          )}
        </div>
      ),
    },
    {
      header: 'Valor',
      accessor: (item: any) => (
        <span style={{ fontWeight: 900, color: 'hsl(var(--brand))', fontSize: '14px' }}>
          R$ {Number(item.amount).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}
        </span>
      ),
    },
    {
      header: 'Status',
      accessor: (item: any) => (
        <span
          style={{
            padding: '4px 12px',
            borderRadius: '20px',
            fontSize: '10px',
            fontWeight: 800,
            textTransform: 'uppercase',
            background:
              item.status === 'atrasado' || item.status === 'estornado'
                ? '#fef2f2'
                : item.status === 'pendente'
                  ? '#fffbeb'
                  : item.status === 'cancelado'
                    ? '#f1f5f9'
                    : '#f0fdf4',
            color:
              item.status === 'atrasado' || item.status === 'estornado'
                ? '#ef4444'
                : item.status === 'pendente'
                  ? '#f59e0b'
                  : item.status === 'cancelado'
                    ? '#64748b'
                    : '#10b981',
          }}
        >
          {item.status}
        </span>
      ),
    },
    {
      header: 'Ação',
      accessor: (item: any) =>
        item.status === 'pendente' || item.status === 'atrasado' ? (
          <button
            className="primary-btn"
            onClick={() => handlePayInvoice(item)}
            style={{
              padding: '8px 16px',
              borderRadius: '8px',
              background: item.status === 'atrasado' ? '#ef4444' : 'hsl(var(--brand))',
              border: 'none',
              color: '#fff',
              fontWeight: 800,
              cursor: 'pointer',
              fontSize: '11px',
              textTransform: 'uppercase',
            }}
          >
            Pagar Agora
          </button>
        ) : (
          <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
            <span
              style={{
                color: '#94a3b8',
                fontSize: '11px',
                fontWeight: 700,
                background: 'hsl(var(--bg-main))',
                padding: '6px 12px',
                borderRadius: '8px',
              }}
            >
              Finalizada
            </span>
            <button
              className="icon-btn-secondary"
              title="Visualizar Recibo"
              onClick={() => {
                setSelectedInvoice(item);
                setIsReceiptOpen(true);
              }}
              style={{
                background: 'transparent',
                color: '#10b981',
                border: '1px solid #10b981',
                padding: '6px 10px',
                borderRadius: '8px',
                cursor: 'pointer',
              }}
            >
              <Receipt size={14} />
            </button>
            {(item.receipt_url || item.invoice_pdf) && (
              <button
                className="icon-btn-secondary"
                title="Baixar PDF"
                onClick={() => window.open(item.receipt_url || item.invoice_pdf, '_blank')}
                style={{
                  background: 'transparent',
                  color: '#94a3b8',
                  border: '1px solid #334155',
                  padding: '6px 10px',
                  borderRadius: '8px',
                  cursor: 'pointer',
                }}
              >
                <HardDrive size={14} />
              </button>
            )}
          </div>
        ),
    },
  ];

  return (
    <div className="admin-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Administração', href: '/admin/intelligence' },
              { label: 'Assinatura & Planos' },
            ]}
          />
          <h1 className="page-title">Assinatura & Planos</h1>
          <p className="page-subtitle">Gerencie seu plano atual, faturas e opções de upgrade.</p>
        </div>
      </header>

      {erroCarga && (
        <div
          role="alert"
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: 12,
            margin: '0 0 24px 0',
            padding: '12px 16px',
            borderRadius: 12,
            border: '1px solid rgba(239, 68, 68, 0.35)',
            background: 'rgba(239, 68, 68, 0.08)',
            color: '#ef4444',
            fontWeight: 600,
          }}
        >
          <span>{erroCarga}</span>
          <button className="glass-btn secondary" onClick={() => setRecarregar((n) => n + 1)}>
            Tentar de novo
          </button>
        </div>
      )}

      <div className="next-gen-kpi-grid" style={{ marginBottom: '32px' }}>
        <CartaoDeUso
          label="Usuários ativos"
          usado={billingStats.usersCount}
          limite={billingStats.usersLimit}
          icon={Users}
          unidade=""
        />
        <CartaoDeUso
          label="Animais"
          usado={billingStats.animalsCount ?? 0}
          indisponivel={billingStats.animalsCount === null}
          limite={billingStats.animalsLimit}
          icon={Activity}
          unidade=""
        />
        <CartaoDeUso
          label="Fazendas"
          usado={billingStats.farmsCount}
          limite={billingStats.farmsLimit}
          icon={MapPin}
          unidade=""
        />
        <CartaoDeUso
          label="Armazenamento"
          usado={bytesParaGb(billingStats.storageBytes ?? 0)}
          textoUsado={formatarBytes(billingStats.storageBytes ?? 0)}
          indisponivel={billingStats.storageBytes === null}
          limite={billingStats.storageLimit}
          icon={HardDrive}
          unidade=" GB"
        />
        <TauzeStatCard
          label="Vigência do plano"
          value={billingStats.daysLeft === null ? '—' : `${billingStats.daysLeft} dias`}
          change={billingStats.daysLeft === null ? 'Sem data de renovação' : 'Até a renovação'}
          trend="down"
          icon={Clock}
          color={
            billingStats.daysLeft !== null && billingStats.daysLeft < 5 ? '#ef4444' : '#10b981'
          }
          periodLabel="Renovação"
          progress={Math.min(100, Math.round(((billingStats.daysLeft ?? 0) / 30) * 100))}
          sparkline={[]}
        />
        <TauzeStatCard
          label="Módulos ativos"
          value={billingStats.activeModules.replace('/', ' de ')}
          change={`${billingStats.activeModules.replace('/', ' de ')} módulos no plano`}
          trend="up"
          icon={LayoutGrid}
          color="#3b82f6"
          periodLabel="No seu plano"
          progress={Math.round(
            (Number(billingStats.activeModules.split('/')[0]) /
              Math.max(1, Number(billingStats.activeModules.split('/')[1]))) *
              100
          )}
          sparkline={[]}
        />
      </div>

      {tenant?.id && isValidUUID(tenant.id) && <UsoDoEstoqueCard tenantId={tenant.id} />}
      {tenant?.id && isValidUUID(tenant.id) && <UsoDaFrotaCard tenantId={tenant.id} />}

      {tenant?.id && isValidUUID(tenant.id) && (
        <DadosDeCobrancaCard
          tenantId={tenant.id}
          aoCarregar={setDocumentoOk}
          abrirSinal={sinalDadosCobranca}
        />
      )}

      {tenant?.id && isValidUUID(tenant.id) && (
        <EncerramentoDaContaCard tenantId={tenant.id} aoMudar={() => setRecarregar((n) => n + 1)} />
      )}

      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: '24px',
          marginBottom: '32px',
        }}
      >
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'plan' ? 'active' : ''}`}
            onClick={() => setActiveTab('plan')}
          >
            Plano & Upgrade
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'addons' ? 'active' : ''}`}
            onClick={() => setActiveTab('addons')}
          >
            Módulos Extras
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'invoices' ? 'active' : ''}`}
            onClick={() => setActiveTab('invoices')}
          >
            Histórico de Faturas
          </button>
        </div>
      </div>

      <div className="management-content">
        {activeTab === 'plan' && (
          <>
            <div style={{ marginBottom: '40px' }}>
              <div
                style={{
                  background: 'linear-gradient(135deg, #1e293b 0%, #0f172a 100%)',
                  borderRadius: '24px',
                  padding: 'clamp(20px, 5vw, 40px)',
                  color: 'white',
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  boxShadow: '0 20px 40px -12px rgba(0,0,0,0.3)',
                  position: 'relative',
                  overflow: 'hidden',
                  border: '1px solid rgba(255,255,255,0.1)',
                }}
              >
                <div
                  style={{
                    position: 'absolute',
                    right: '-50px',
                    top: '-50px',
                    width: '300px',
                    height: '300px',
                    background:
                      'radial-gradient(circle, rgba(16, 185, 129, 0.15) 0%, transparent 70%)',
                    borderRadius: '50%',
                  }}
                />

                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '32px',
                    position: 'relative',
                    zIndex: 1,
                  }}
                >
                  <div
                    style={{
                      width: '100px',
                      height: '100px',
                      background: 'rgba(16, 185, 129, 0.1)',
                      borderRadius: '28px',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      border: '1px solid rgba(16, 185, 129, 0.2)',
                      boxShadow: 'inset 0 0 20px rgba(16, 185, 129, 0.1)',
                    }}
                  >
                    <ShieldCheck size={50} color="#10b981" />
                  </div>
                  <div>
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '16px',
                        marginBottom: '8px',
                      }}
                    >
                      <h2
                        style={{
                          margin: 0,
                          fontSize: '28px',
                          fontWeight: 900,
                          letterSpacing: '-0.5px',
                        }}
                      >
                        {nomeExibidoDoPlano(
                          tenant?.plano ||
                            (tenant?.settings?.plan as { name?: string } | undefined)?.name
                        )}
                      </h2>
                      <span
                        style={{
                          padding: '6px 14px',
                          background: 'rgba(148, 163, 184, 0.15)',
                          color: corDoTom(situacao.tom),
                          borderRadius: '20px',
                          fontSize: '11px',
                          fontWeight: 900,
                          textTransform: 'uppercase',
                          letterSpacing: '1px',
                          border: '1px solid rgba(16, 185, 129, 0.3)',
                        }}
                      >
                        {situacao.selo}
                      </span>
                    </div>
                    <p style={{ margin: 0, fontSize: '15px', color: '#94a3b8', fontWeight: 500 }}>
                      Faturamento Mensal •{' '}
                      <span style={{ color: corDoTom(situacao.tom), fontWeight: 700 }}>
                        {situacao.subtitulo}
                      </span>
                    </p>
                  </div>
                </div>

                <div style={{ textAlign: 'right', position: 'relative', zIndex: 1 }}>
                  <p
                    style={{
                      margin: 0,
                      fontSize: '12px',
                      color: '#64748b',
                      textTransform: 'uppercase',
                      fontWeight: 800,
                      letterSpacing: '1.5px',
                      marginBottom: '12px',
                    }}
                  >
                    KPIs DE CONSUMO
                  </p>
                  <div style={{ display: 'flex', gap: '40px', justifyContent: 'flex-end' }}>
                    <div style={{ textAlign: 'center' }}>
                      <h4 style={{ margin: 0, fontSize: '22px', fontWeight: 900 }}>
                        {billingStats.usersCount}/{billingStats.usersLimit}
                      </h4>
                      <p style={{ margin: 0, fontSize: '11px', color: '#64748b', fontWeight: 700 }}>
                        Usuários
                      </p>
                    </div>
                    <div style={{ textAlign: 'center' }}>
                      <h4 style={{ margin: 0, fontSize: '22px', fontWeight: 900 }}>
                        {billingStats.storageBytes === null
                          ? '—'
                          : formatarBytes(billingStats.storageBytes)}
                      </h4>
                      <p style={{ margin: 0, fontSize: '11px', color: '#64748b', fontWeight: 700 }}>
                        Storage
                      </p>
                    </div>
                  </div>
                </div>
              </div>
            </div>

            <div style={{ marginBottom: '48px' }}>
              {loading ? (
                <div
                  style={{
                    display: 'grid',
                    gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 320px), 1fr))',
                    gap: '24px',
                  }}
                >
                  {[1, 2].map((i) => (
                    <div key={i} className="tauze-card-skeleton" style={{ height: '400px' }} />
                  ))}
                </div>
              ) : (
                <div
                  style={{
                    display: 'grid',
                    gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 320px), 1fr))',
                    gap: '32px',
                  }}
                >
                  {plans
                    .filter((p) => p.price > 0 && p.is_public !== false)
                    .map((plan) => (
                      <motion.div
                        key={plan.id}
                        whileHover={{ y: -12, scale: 1.02 }}
                        transition={{ type: 'spring', stiffness: 300, damping: 20 }}
                        className={`pricing-card-premium ${plan.isPopular ? 'popular' : 'standard'}`}
                      >
                        {/* Decorative background blur */}
                        {plan.isPopular && <div className="popular-blur-bg" />}

                        {plan.isPopular && <div className="popular-badge">MAIS ESCOLHIDO</div>}

                        <div className="plan-header-content">
                          <div className="plan-icon-wrapper">
                            {plan.isPopular ? (
                              <TrendingUp size={24} color="#10b981" />
                            ) : (
                              <LayoutGrid size={24} className="standard-icon" />
                            )}
                          </div>
                          <h4 className="plan-name">{plan.name}</h4>
                          <div className="plan-price-wrapper">
                            <span className="price-currency">R$</span>
                            <h3 className="price-amount">
                              {plan.price.toLocaleString('pt-BR', { minimumFractionDigits: 0 })}
                            </h3>
                            <span className="price-period">
                              {plan.billing_cycle === 'annual' ? '/ano' : '/mês'}
                            </span>
                          </div>
                          <p className="plan-desc">
                            {plan.description ||
                              `Infraestrutura sob medida para suportar operações de até ${plan.users_limit} usuários simultâneos.`}
                          </p>
                        </div>

                        <div className="plan-features-wrapper">
                          <div className="plan-divider" />
                          <div className="features-list">
                            {limitesDoPlano(plan).map((l) => (
                              <div key={l} className="feature-item">
                                <div className="feature-check-wrapper">
                                  <Check size={14} className="feature-check-icon" strokeWidth={3} />
                                </div>
                                <span className="feature-text">{l}</span>
                              </div>
                            ))}
                            {(Array.isArray(plan.features) ? plan.features : []).map(
                              (f: string, i: number) => (
                                <div key={i} className="feature-item">
                                  <div className="feature-check-wrapper">
                                    <Check
                                      size={14}
                                      className="feature-check-icon"
                                      strokeWidth={3}
                                    />
                                  </div>
                                  <span className="feature-text">{f}</span>
                                </div>
                              )
                            )}
                          </div>
                        </div>

                        {(() => {
                          const ehAtual = plan.name?.toLowerCase() === planoAtualNome.toLowerCase();
                          const ehAgendado =
                            !!trocaAgendadaEm &&
                            plan.name?.toLowerCase() === (trocaAgendadaPara || '').toLowerCase();
                          // plano atual com troca agendada: o botão vira "manter" (cancela o agendamento)
                          const bloqueado =
                            isChangingPlan || ehAgendado || (ehAtual && !trocaAgendadaEm);
                          return (
                            <button
                              className={
                                ehAtual || ehAgendado
                                  ? 'glass-btn standard-action-btn'
                                  : plan.isPopular
                                    ? 'premium-action-btn popular-btn'
                                    : 'glass-btn standard-action-btn'
                              }
                              style={bloqueado ? { opacity: 0.6, cursor: 'not-allowed' } : {}}
                              onClick={() => {
                                if (!bloqueado) {
                                  handleUpgradePlan(plan);
                                }
                              }}
                              disabled={bloqueado}
                            >
                              {ehAgendado
                                ? `TROCA AGENDADA PARA ${dataCurta(trocaAgendadaEm)}`
                                : ehAtual
                                  ? trocaAgendadaEm
                                    ? 'MANTER ESTE PLANO'
                                    : 'PLANO ATUAL'
                                  : isChangingPlan
                                    ? 'AGUARDE...'
                                    : `MUDAR PARA ${plan.name}`}
                            </button>
                          );
                        })()}
                      </motion.div>
                    ))}
                </div>
              )}
            </div>
          </>
        )}

        {activeTab === 'invoices' && (
          <div>
            {invoicesLoading ? (
              <LoadingSkeleton variant="table" rows={5} columns={5} fullScreen={false} />
            ) : (
              <>
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: '24px',
                    marginBottom: '24px',
                  }}
                >
                  <div className="tauze-tab-group">
                    <button
                      className={`tauze-tab-item ${statusFilter === 'all' ? 'active' : ''}`}
                      onClick={() => setStatusFilter('all')}
                    >
                      Todas Faturas
                    </button>
                    <button
                      className={`tauze-tab-item ${statusFilter === 'pendente' ? 'active' : ''}`}
                      onClick={() => setStatusFilter('pendente')}
                    >
                      Pendentes
                    </button>
                    <button
                      className={`tauze-tab-item ${statusFilter === 'pago' ? 'active' : ''}`}
                      onClick={() => setStatusFilter('pago')}
                    >
                      Pagas
                    </button>
                  </div>

                  <div className="tauze-search-wrapper">
                    <Search size={18} className="s-icon" />
                    <input
                      type="text"
                      className="tauze-search-input"
                      placeholder="Buscar por descrição..."
                      value={searchQuery}
                      onChange={(e) => setSearchQuery(e.target.value)}
                    />
                  </div>

                  <div className="tauze-filter-group">
                    <button
                      type="button"
                      className={`icon-btn-secondary ${isFilterOpen ? 'active' : ''}`}
                      title="Filtros Avançados"
                      onClick={() => setIsFilterOpen(!isFilterOpen)}
                      style={{
                        background: isFilterOpen ? 'hsl(var(--brand) / 0.1)' : 'transparent',
                        color: isFilterOpen ? 'hsl(var(--brand))' : 'inherit',
                      }}
                    >
                      <Filter size={20} />
                    </button>
                  </div>
                </div>

                <BillingFilterModal
                  isOpen={isFilterOpen}
                  onClose={() => setIsFilterOpen(false)}
                  filters={filterValues}
                  setFilters={setFilterValues}
                />

                <ModernTable
                  emptyState={
                    <EmptyState
                      title="Nenhum registro encontrado"
                      description="Sua busca não retornou resultados."
                      icon={Search}
                    />
                  }
                  data={invoices}
                  columns={invoiceColumns}
                  loading={invoicesLoading}
                  hideHeader={true}
                  totalCount={totalCount}
                  currentPage={page}
                  onPageChange={setPage}
                  itemsPerPage={pageSize}
                />
              </>
            )}
          </div>
        )}

        {activeTab === 'addons' && (
          <div className="animate-slide-up">
            <div style={{ marginBottom: '40px' }}>
              <h3 style={{ fontSize: '16px', fontWeight: 800, marginBottom: '8px' }}>
                Módulos e Recursos Extras
              </h3>
              <p style={{ color: '#64748b', fontSize: '14px', marginBottom: '32px' }}>
                Escale sua operação adquirindo recursos avulsos sem precisar mudar de plano.
              </p>

              {addons.length === 0 ? (
                <EmptyState
                  title="Nenhum módulo extra"
                  description="Ainda não existem add-ons disponíveis para contratação."
                  icon={LayoutGrid}
                />
              ) : (
                <div
                  style={{
                    display: 'grid',
                    gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 300px), 1fr))',
                    gap: '24px',
                  }}
                >
                  {addons
                    .filter((addon) => {
                      // 1. Ocultar addons inelegíveis (se eligible_plans existir e não for vazio)
                      if (
                        addon.metadata?.eligible_plans &&
                        Array.isArray(addon.metadata.eligible_plans) &&
                        addon.metadata.eligible_plans.length > 0
                      ) {
                        const currentPlan = tenant?.plano || 'Free';
                        if (!addon.metadata.eligible_plans.includes(currentPlan)) {
                          return false;
                        }
                      }

                      // 2. Ocultar Módulos que já estão inclusos no plano do cliente
                      const typeLower = (addon.type || '').toLowerCase();
                      if (typeLower === 'module' || typeLower === 'módulo') {
                        const planModules = tenant?.plan_details?.modules;
                        if (planModules === null) {
                          // Plano irrestrito/legado -> Tem acesso a tudo. Não vende módulo extra.
                          return false;
                        } else if (Array.isArray(planModules)) {
                          // Se tiver module_id
                          if (addon.metadata?.module_id) {
                            const moduleId = addon.metadata.module_id;
                            const parentModule = moduleId.includes(':')
                              ? moduleId.split(':')[0]
                              : null;
                            const isAlreadyInPlan =
                              planModules.includes(moduleId) ||
                              (parentModule ? planModules.includes(parentModule) : false);
                            if (isAlreadyInPlan) {
                              return false; // Esconde se já possui
                            }
                          } else {
                            // Fallback heurístico pelo nome do addon
                            const nameLower = addon.name.toLowerCase();
                            if (
                              nameLower.includes('b.i') ||
                              nameLower.includes('analytics') ||
                              nameLower.includes('bi ')
                            ) {
                              // Assumimos que 'Dashboard' ou 'Intelligence Hub' cobre BI
                              if (
                                planModules.includes('Dashboard') ||
                                planModules.includes('Intelligence Hub')
                              ) {
                                return false;
                              }
                            }
                          }
                        }
                      }

                      if (typeLower === 'combo') {
                        const planModules = tenant?.plan_details?.modules;
                        if (planModules === null) {
                          return false;
                        } else if (Array.isArray(planModules) && addon.metadata?.combo_modules) {
                          const comboModules = addon.metadata.combo_modules;
                          if (comboModules.length > 0) {
                            const alreadyHasAll = comboModules.every((m: string) => {
                              const parentModule = m.includes(':') ? m.split(':')[0] : null;
                              return (
                                planModules.includes(m) ||
                                (parentModule ? planModules.includes(parentModule) : false)
                              );
                            });
                            if (alreadyHasAll) {
                              return false;
                            }
                          }
                        }
                      }

                      return true;
                    })
                    .map((addon) => {
                      const { situacao, contratacao } = situacaoDoAddon(addon.id, tenantAddons);
                      const isSubscribed = situacao === 'ativo';
                      const isButtonDisabled = isSubscribed;
                      const faturaDoAddon = contratacao
                        ? faturasAddon.find((fa) => fa.target_addon_id === contratacao.id)
                        : undefined;
                      const originalPrice = addon.metadata?.original_price;
                      const discountPercent =
                        originalPrice && originalPrice > Number(addon.price)
                          ? Math.round((1 - Number(addon.price) / originalPrice) * 100)
                          : null;

                      return (
                        <div
                          key={addon.id}
                          style={{
                            background: 'hsl(var(--bg-card))',
                            border: `1px solid ${isButtonDisabled ? '#10b981' : 'var(--border)'}`,
                            borderRadius: '24px',
                            padding: '24px',
                            position: 'relative',
                            overflow: 'hidden',
                          }}
                        >
                          {isSubscribed && (
                            <div
                              style={{
                                position: 'absolute',
                                top: 16,
                                right: 16,
                                background: '#10b981',
                                color: '#fff',
                                padding: '4px 10px',
                                borderRadius: '12px',
                                fontSize: '10px',
                                fontWeight: 800,
                              }}
                            >
                              ATIVO
                            </div>
                          )}
                          <h4
                            style={{
                              fontSize: '16px',
                              fontWeight: 800,
                              marginBottom: '8px',
                              paddingRight: '100px',
                            }}
                          >
                            {addon.name}
                          </h4>
                          <p
                            style={{
                              color: '#64748b',
                              fontSize: '13px',
                              marginBottom: '24px',
                              minHeight: '40px',
                            }}
                          >
                            {addon.description}
                          </p>
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'flex-end',
                              justifyContent: 'space-between',
                            }}
                          >
                            <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
                              {originalPrice && originalPrice > Number(addon.price) && (
                                <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                                  <del
                                    style={{
                                      color: '#94a3b8',
                                      fontSize: '12px',
                                      textDecoration: 'line-through',
                                    }}
                                  >
                                    R${' '}
                                    {Number(originalPrice).toLocaleString('pt-BR', {
                                      minimumFractionDigits: 2,
                                    })}
                                  </del>
                                  {discountPercent && (
                                    <span
                                      style={{
                                        background: '#22c55e',
                                        color: '#fff',
                                        borderRadius: '4px',
                                        padding: '2px 6px',
                                        fontSize: '10px',
                                        fontWeight: 800,
                                      }}
                                    >
                                      {discountPercent}% OFF
                                    </span>
                                  )}
                                </div>
                              )}
                              <div>
                                <span
                                  style={{
                                    fontSize: '24px',
                                    fontWeight: 900,
                                    color: 'hsl(var(--text-main))',
                                  }}
                                >
                                  R${' '}
                                  {Number(addon.price).toLocaleString('pt-BR', {
                                    minimumFractionDigits: 2,
                                  })}
                                </span>
                                <span
                                  style={{ fontSize: '12px', color: '#94a3b8', marginLeft: '4px' }}
                                >
                                  /{addon.billing_cycle === 'monthly' ? 'mês' : 'ano'}
                                </span>
                              </div>
                            </div>
                            <AcoesDoAddon
                              situacao={situacao}
                              validoAte={contratacao?.current_period_end}
                              podePagar={!!faturaDoAddon}
                              ocupado={confirmandoAddon || gerandoCobranca}
                              onAdicionar={() => abrirAddon(addon, 'add')}
                              onCancelar={() => abrirAddon(addon, 'cancel')}
                              onPagar={() => faturaDoAddon && handlePayInvoice(faturaDoAddon)}
                            />
                          </div>
                        </div>
                      );
                    })}
                </div>
              )}
            </div>
          </div>
        )}
      </div>

      <InvoiceReceiptModal
        isOpen={isReceiptOpen}
        onClose={() => setIsReceiptOpen(false)}
        invoice={selectedInvoice}
      />

      <EscolherFormaPagamentoModal
        isOpen={!!planoEscolhido || !!faturaEscolhida || !!addonEscolhido}
        titulo={
          addonEscolhido
            ? addonEscolhido.name
            : faturaEscolhida
              ? faturaEscolhida.plan_name
              : planoEscolhido?.name || ''
        }
        valor={Number(
          addonEscolhido
            ? (simAddon?.valor_agora ?? addonEscolhido.price ?? 0)
            : faturaEscolhida
              ? faturaEscolhida.amount
              : (simulacao?.valor_agora ?? planoEscolhido?.price ?? 0)
        )}
        carregando={gerandoCobranca}
        onEscolher={confirmarForma}
        onClose={() => {
          setPlanoEscolhido(null);
          setFaturaEscolhida(null);
          setSimulacao(null);
          setPlanoAlvo(null);
          if (addonEscolhido) {
            fecharAddon();
          }
        }}
      />

      <ConfirmarAlteracaoModal
        isOpen={confirmandoAddon}
        texto={simAddon ? textoDoAddon(simAddon) : null}
        rotulo="Confirmar módulo extra"
        tituloCalculando="Calculando…"
        tituloErro="Não foi possível continuar"
        erro={erroAddon}
        carregando={ocupadoAddon}
        onConfirmar={aoConfirmarAddon}
        onClose={fecharAddon}
      />

      <ConfirmarAlteracaoModal
        isOpen={confirmandoTroca}
        simulacao={simulacao}
        erro={erroSimulacao}
        cupom={{
          valor: cupom,
          aoMudar: setCupom,
          aoAplicar: aplicarCupom,
          aplicado: cupomAplicado,
        }}
        carregando={isChangingPlan}
        onConfirmar={aoConfirmarTroca}
        onClose={fecharTroca}
      />

      <EmbeddedCheckoutModal
        isOpen={isEmbeddedCheckoutOpen}
        onClose={() => setIsEmbeddedCheckoutOpen(false)}
        transparentData={transparentData}
        amount={checkoutAmount}
        faturaId={checkoutFaturaId}
        onPago={() => setRecarregar((n) => n + 1)}
      />

      <style>{`
        .pricing-card-premium {
          position: relative;
          padding: 40px;
          border-radius: 32px;
          overflow: hidden;
          display: flex;
          flex-direction: column;
        }
        .pricing-card-premium.standard {
          background: linear-gradient(145deg, #ffffff 0%, #f8fafc 100%);
          border: 1px solid rgba(203, 213, 225, 0.5);
          box-shadow: 0 10px 30px -10px rgba(0,0,0,0.05);
        }
        .pricing-card-premium.popular {
          background: linear-gradient(145deg, #ffffff 0%, #f0fdf4 100%);
          border: 2px solid #10b981;
          box-shadow: 0 20px 40px -10px rgba(16, 185, 129, 0.15);
        }

        .popular-blur-bg {
          position: absolute; top: -50px; right: -50px; width: 200px; height: 200px; 
          background: radial-gradient(circle, rgba(16, 185, 129, 0.15) 0%, transparent 70%); 
          border-radius: 50%; filter: blur(20px);
        }

        .popular-badge {
          position: absolute; top: 24px; right: 24px; 
          background: linear-gradient(135deg, #10b981 0%, #059669 100%); color: white; 
          padding: 6px 16px; border-radius: 20px; font-size: 10px; font-weight: 900; 
          text-transform: uppercase; letter-spacing: 1.5px; box-shadow: 0 4px 12px rgba(16, 185, 129, 0.3);
        }

        .plan-header-content { margin-bottom: 32px; position: relative; z-index: 1; }
        .plan-icon-wrapper {
          width: 48px; height: 48px; border-radius: 16px; 
          display: flex; align-items: center; justify-content: center; margin-bottom: 24px;
        }
        .standard .plan-icon-wrapper { background: rgba(59, 130, 246, 0.1); }
        .popular .plan-icon-wrapper { background: rgba(16, 185, 129, 0.1); }
        .standard-icon { color: #3b82f6; }

        .plan-name { font-size: 13px; font-weight: 900; text-transform: uppercase; margin: 0 0 16px; letter-spacing: 1.5px; }
        .standard .plan-name { color: #64748b; }
        .popular .plan-name { color: #059669; }

        .plan-price-wrapper { display: flex; align-items: flex-start; gap: 4px; }
        .price-currency { font-size: 18px; font-weight: 800; color: hsl(var(--text-main)); margin-top: 6px; }
        .price-amount { margin: 0; font-size: 56px; font-weight: 900; color: hsl(var(--text-main)); letter-spacing: -2px; line-height: 1; }
        .price-period { font-size: 16px; font-weight: 600; color: #94a3b8; align-self: flex-end; margin-bottom: 8px; }

        .plan-desc { color: #64748b; font-size: 14px; margin: 20px 0 0; font-weight: 500; line-height: 1.6; }

        .plan-features-wrapper { flex: 1; margin-bottom: 36px; position: relative; z-index: 1; }
        .plan-divider { height: 1px; background: linear-gradient(90deg, rgba(203, 213, 225, 0.5) 0%, transparent 100%); margin-bottom: 24px; }
        .features-list { display: flex; flex-direction: column; gap: 16px; }
        .feature-item { display: flex; align-items: center; gap: 12px; }

        .feature-check-wrapper {
          width: 24px; height: 24px; border-radius: 50%; display: flex; align-items: center; justify-content: center; flex-shrink: 0;
        }
        .standard .feature-check-wrapper { background: hsl(var(--bg-main)); }
        .popular .feature-check-wrapper { background: linear-gradient(135deg, #10b981 0%, #059669 100%); box-shadow: 0 4px 10px rgba(16, 185, 129, 0.2); }
        .standard .feature-check-icon { color: #64748b; }
        .popular .feature-check-icon { color: #ffffff; }

        .feature-text { font-size: 14px; color: hsl(var(--text-main)); font-weight: 600; }

        .standard-action-btn {
          width: 100%; padding: 20px; border-radius: 16px; font-weight: 900; font-size: 13px; 
          text-transform: uppercase; letter-spacing: 1px; cursor: pointer; transition: all 0.3s ease; position: relative; z-index: 1;
          background: hsl(var(--bg-card)); color: hsl(var(--text-main)); border: 2px solid #e2e8f0;
        }
        .popular-btn {
          width: 100%; padding: 20px; border-radius: 16px; font-weight: 900; font-size: 13px; 
          text-transform: uppercase; letter-spacing: 1px; cursor: pointer; transition: all 0.3s ease; position: relative; z-index: 1;
          background: linear-gradient(135deg, #10b981 0%, #059669 100%); color: #fff; border: none; box-shadow: 0 15px 30px -10px rgba(16, 185, 129, 0.4);
        }

        /* DARK MODE OVERRIDES */
        [data-theme='dark'] .pricing-card-premium.standard {
          background: linear-gradient(145deg, #1e293b 0%, #0f172a 100%);
          border-color: #334155;
        }
        [data-theme='dark'] .pricing-card-premium.popular {
          background: linear-gradient(145deg, #1e293b 0%, #064e3b 100%);
        }
        [data-theme='dark'] .standard .plan-name { color: #94a3b8; }
        [data-theme='dark'] .plan-desc { color: #cbd5e1; }
        [data-theme='dark'] .plan-divider { background: linear-gradient(90deg, rgba(51, 65, 85, 0.5) 0%, transparent 100%); }
        [data-theme='dark'] .standard .feature-check-wrapper { background: #334155; }
        [data-theme='dark'] .standard .feature-check-icon { color: #94a3b8; }
        [data-theme='dark'] .standard-action-btn {
          background: #1e293b;
          border-color: #334155;
          color: #f8fafc;
        }
        [data-theme='dark'] .standard-action-btn:hover { background: #334155; }
      `}</style>
    </div>
  );
};
