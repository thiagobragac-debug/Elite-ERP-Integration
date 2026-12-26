import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { hojeBrasilia, hojeMaisDiasBrasilia } from '../utils/date';
import { useDepoisDaTela } from '../lib/depoisDaTela';
import { guardarDeHoje, lerDeHoje } from '../lib/umaVezPorDia';
import { useFarmFilter } from './useFarmFilter';
import { situacaoDoCertificado } from '../utils/certificadoPfx';
import { lerTudo } from '../utils/supabasePaging';

interface SidebarAlertsData {
  lotes: number;
  financeiro: number; // total (pagar + receber) — usado no badge do módulo
  financeiroPagar: number; // apenas contas a pagar vencidas
  financeiroReceber: number; // apenas contas a receber vencidas
  sanidade: number;
  configuracoes: number;
}

interface UseSidebarAlertsReturn {
  alerts: SidebarAlertsData;
  loading: boolean;
  refresh: () => void;
}

export const useSidebarAlerts = (): UseSidebarAlertsReturn => {
  const { activeTenantId, activeFarmId, applyFarmFilter } = useFarmFilter();
  const depoisDaTela = useDepoisDaTela();

  const fetchAlerts = async (): Promise<SidebarAlertsData> => {
    if (!activeTenantId) {
      return {
        lotes: 0,
        financeiro: 0,
        financeiroPagar: 0,
        financeiroReceber: 0,
        sanidade: 0,
        configuracoes: 0,
      };
    }

    // dia de hoje no Brasil (toISOString usa UTC e adianta o "vencido" no fim da tarde)
    const today = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' });

    // 1. Query Lotes (status = 'PENDENTE' or 'DIVERGENTE')
    let lotesQuery = supabase
      .from('lotes')
      .select('id', { count: 'exact', head: true })
      .eq('tenant_id', activeTenantId)
      .in('status', ['PENDENTE', 'DIVERGENTE', 'pendente', 'divergente']);
    lotesQuery = applyFarmFilter(lotesQuery);

    // 2. Query contas_pagar (status != 'PAGO', data_vencimento < today)
    let pagarQuery = supabase
      .from('contas_pagar')
      .select('id', { count: 'exact', head: true })
      .eq('tenant_id', activeTenantId)
      .eq('status', 'PENDENTE')
      .lt('data_vencimento', today);
    pagarQuery = applyFarmFilter(pagarQuery);

    // 3. Query contas_receber (status != 'PAGO', data_vencimento < today)
    let receberQuery = supabase
      .from('contas_receber')
      .select('id', { count: 'exact', head: true })
      .eq('tenant_id', activeTenantId)
      .eq('status', 'PENDENTE') // recebidos e cancelados não são "em atraso"
      .lt('data_vencimento', today);
    receberQuery = applyFarmFilter(receberQuery);

    // 4. Query sanidade carencia_dias (status = 'REALIZADO', carencia_dias > 0)
    let sanidadeQuery = supabase
      .from('sanidade')
      .select('data_manejo, carencia_dias')
      .eq('tenant_id', activeTenantId)
      .eq('status', 'REALIZADO')
      .gt('carencia_dias', 0)
      // carência não passa de um ano: o histórico antigo só empurrava os manejos recentes para fora das 1.000 linhas
      .gte('data_manejo', hojeMaisDiasBrasilia(-400));
    sanidadeQuery = applyFarmFilter(sanidadeQuery);

    // 5. Query saas_invoices (status != 'pago') for configurations
    const invoicesQuery = supabase
      .from('saas_invoices')
      .select('id', { count: 'exact', head: true })
      .eq('tenant_id', activeTenantId)
      .neq('status', 'pago')
      .eq('tenant_id', activeTenantId);

    // Parallel execution of queries
    const [lotesRes, pagarRes, receberRes, sanidadeRes, invoicesRes] = await Promise.all([
      lotesQuery,
      pagarQuery,
      receberQuery,
      sanidadeQuery,
      invoicesQuery,
    ]);

    // Calculate sanidade count based on carencia (data_manejo + carencia_dias > today)
    let sanidadeCount = 0;
    const todayDate = new Date();
    if (sanidadeRes.data && !sanidadeRes.error) {
      sanidadeCount = (sanidadeRes.data as any[]).filter((s: any) => {
        if (!s.data_manejo || !s.carencia_dias) {
          return false;
        }
        const release = new Date(s.data_manejo);
        release.setDate(release.getDate() + Number(s.carencia_dias));
        return release > todayDate;
      }).length;
    }

    const lotesCount = lotesRes.error ? 0 : lotesRes.count || 0;
    const pagarCount = pagarRes.error ? 0 : pagarRes.count || 0;
    const receberCount = receberRes.error ? 0 : receberRes.count || 0;
    const financeiroCount = pagarCount + receberCount;
    const configCount = invoicesRes.error ? 0 : invoicesRes.count || 0;

    return {
      lotes: lotesCount,
      financeiro: financeiroCount,
      financeiroPagar: pagarCount,
      financeiroReceber: receberCount,
      sanidade: sanidadeCount,
      configuracoes: configCount,
    };
  };

  const { data, isLoading, refetch } = useQuery<SidebarAlertsData>({
    queryKey: ['sidebar-alerts', activeTenantId, activeFarmId],
    queryFn: fetchAlerts,
    enabled: !!activeTenantId && depoisDaTela,
    staleTime: 5 * 60 * 1000, // 5min — alinhado com padrão global do QueryProvider (evita 10x mais queries em sessões longas)
    refetchInterval: 5 * 60 * 1000, // Atualização em background a cada 5min
  });

  // Certificados digitais vencidos ou a 30 dias de vencer. A situação só muda de um dia para o outro ou quando
  // alguém troca o certificado (a tela de certificados chama `esquecer`): uma consulta por dia basta.
  const certificados = useQuery<number>({
    queryKey: ['certificados-alerta', activeTenantId, hojeBrasilia()],
    enabled: !!activeTenantId && depoisDaTela,
    staleTime: Infinity,
    retry: false,
    queryFn: async () => {
      const guardado = lerDeHoje('aparelho', 'certificados', activeTenantId!);
      if (guardado !== null) {
        return guardado;
      }
      const { data: lista, error } = await supabase.rpc('get_certificados_digitais', {
        p_tenant_id: activeTenantId!,
      });
      // quem não pode ver os certificados fica sem o aviso; falha não é guardada
      if (error || !Array.isArray(lista)) {
        throw error ?? new Error('Certificados não lidos');
      }
      const total = lista.filter(
        (c: any) => c.data_vencimento && situacaoDoCertificado(c.data_vencimento) !== 'valido'
      ).length;
      guardarDeHoje('aparelho', 'certificados', activeTenantId!, total);
      return total;
    },
  });

  const alertas = data || {
    lotes: 0,
    financeiro: 0,
    financeiroPagar: 0,
    financeiroReceber: 0,
    sanidade: 0,
    configuracoes: 0,
  };

  return {
    alerts: { ...alertas, configuracoes: alertas.configuracoes + (certificados.data ?? 0) },
    loading: isLoading || certificados.isLoading,
    refresh: refetch,
  };
};
