import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { Shield, Activity, AlertCircle, CheckCircle2 } from 'lucide-react';
import { todayBR, fmtDateBR, withTimeout, buildSparkline } from '../../utils/report-utils';
import { parseLocalDate } from '../../utils/zootecnia';

/**
 * Governança: Logs de Auditoria
 */
export const auditLogs: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 25,
  filters: any = {}
) => {
  const columns = [
    { header: 'Módulo', accessor: 'table_name' },
    { header: 'Ação', accessor: 'action' },
    {
      header: 'Data / Hora',
      accessor: (row: any) =>
        row.timestamp ? new Date(row.timestamp).toLocaleString('pt-BR') : 'N/A',
    },
    { header: 'Operador', accessor: 'user_name' },
    { header: 'Descrição', accessor: 'description' },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    let query = supabase
      .from('audit_logs')
      .select(
        'id, action, entity, entity_id, description, created_at, user_id, old_data, new_data',
        { count: 'exact' }
      )
      .eq('tenant_id', tenantId)
      .order('created_at', { ascending: false })
      .range(from, to);

    if (filters.action && filters.action !== 'ALL') {
      query = query.eq('action', filters.action);
    }
    if (filters.module && filters.module !== 'ALL') {
      query = query.eq('entity', filters.module);
    }
    if (filters.dateStart) {
      query = query.gte('created_at', filters.dateStart);
    }
    if (filters.dateEnd) {
      query = query.lte('created_at', filters.dateEnd);
    }
    if (filters.search) {
      // Vírgula/parênteses quebrariam a sintaxe do .or() do PostgREST.
      const termo = String(filters.search)
        .replace(/[,()%*\\]/g, ' ')
        .trim();
      if (termo) {
        const clausulas = [`description.ilike.%${termo}%`, `entity.ilike.%${termo}%`];
        // A descrição gravada de `pesagens` é só um UUID (o brinco é resolvido na exibição),
        // então buscar "ZZP-A" nunca achava as pesagens do animal. Casa pelo animal_id guardado
        // no registro (novo ou antigo, para exclusões).
        const { data: animaisBusca } = await supabase
          .from('animais')
          .select('id')
          .eq('tenant_id', tenantId)
          .ilike('brinco', `%${termo}%`)
          .limit(50);
        const idsAnimais = (animaisBusca || []).map((a: any) => a.id);
        if (idsAnimais.length > 0) {
          const lista = idsAnimais.join(',');
          clausulas.push(
            `and(entity.eq.pesagens,new_data->>animal_id.in.(${lista}))`,
            `and(entity.eq.pesagens,old_data->>animal_id.in.(${lista}))`
          );
        }
        query = query.or(clausulas.join(','));
      }
    }

    const { data, count, error } = await query;
    if (error) {
      throw error;
    }

    const logs = data || [];

    // O gatilho de auditoria só sabe identificar por brinco/nome/descrição/pedido; `pesagens`
    // não tem nenhuma dessas colunas e o rótulo caía no UUID ("Novo registro: 65722a50-…").
    // Resolve o brinco dos animais das pesagens desta página (uma consulta em lote).
    const registroDe = (l: any) => l.new_data || l.old_data || {};
    const pesagemAnimalIds = [
      ...new Set(
        logs
          .filter((l: any) => l.entity === 'pesagens')
          .map((l: any) => registroDe(l).animal_id)
          .filter(Boolean)
      ),
    ] as string[];
    const brincoPorAnimal = new Map<string, string>();
    if (pesagemAnimalIds.length > 0) {
      const { data: animaisRes } = await supabase
        .from('animais')
        .select('id, brinco')
        .eq('tenant_id', tenantId)
        .in('id', pesagemAnimalIds);
      (animaisRes || []).forEach((a: any) => brincoPorAnimal.set(a.id, a.brinco));
    }
    const descricaoDe = (l: any): string => {
      if (l.entity !== 'pesagens') {
        return l.description || `${l.action} em ${l.entity}`;
      }
      const reg = registroDe(l);
      const brinco = brincoPorAnimal.get(reg.animal_id);
      const verbo =
        l.action === 'INSERT'
          ? 'Nova pesagem'
          : l.action === 'DELETE'
            ? 'Pesagem excluída'
            : 'Pesagem atualizada';
      const peso = reg.peso != null ? `${Number(reg.peso)} kg` : null;
      const dia = parseLocalDate(reg.data_pesagem)?.toLocaleDateString('pt-BR');
      const partes = [brinco ? `#${brinco}` : null, peso, dia ? `em ${dia}` : null].filter(Boolean);
      return partes.length > 0 ? `${verbo}: ${partes.join(' · ')}` : l.description || verbo;
    };

    const inserts = logs.filter((l) => l.action === 'INSERT').length;
    const deletes = logs.filter((l) => l.action === 'DELETE').length;
    const integrity = Math.max(0, 100 - deletes * 5);
    const _lastLogDate = logs.length > 0 ? fmtDateBR(logs[0].created_at) : null;

    return {
      data: logs.map((l) => ({
        id: l.id,
        table_name: l.entity,
        action: l.action,
        timestamp: l.created_at,
        user_name: 'Usuário Tauze',
        description: descricaoDe(l),
        old_data: l.old_data,
        new_data: l.new_data,
        entity_id: l.entity_id,
        animal_brinco:
          l.entity === 'pesagens' ? (brincoPorAnimal.get(registroDe(l).animal_id) ?? null) : null,
      })),
      columns,
      stats: [
        {
          label: 'Integridade Audit',
          subtitle: _lastLogDate
            ? `Último evento em ${_lastLogDate}`
            : `Verificado em ${todayBR()}`,
          sparkline: buildSparkline(logs, 'created_at', null),
          value: count !== null ? `${integrity}%` : '---',
          icon: Shield,
          color: 'hsl(var(--brand))',
          progress: count !== null ? integrity : 0,
          change: integrity === 100 ? 'Sem exclusões' : 'Exclusões detectadas',
          trend: 'neutral' as const,
          periodLabel: 'Fidelity Score',
        },
        {
          label: 'Atividade (24h)',
          subtitle: _lastLogDate ? `Última atividade: ${_lastLogDate}` : 'Sem atividade recente',
          sparkline: buildSparkline(logs, 'created_at', null),
          value: count !== null ? String(count) : '---',
          icon: Activity,
          color: '#3b82f6',
          progress: count && count > 0 ? Math.min(100, count * 5) : 0,
          change: inserts > 0 ? `${inserts} novos registros` : 'Sem atividade',
          trend: 'neutral' as const,
          periodLabel: 'Logs Processados',
        },
        {
          label: 'Alertas Críticos',
          subtitle:
            deletes > 0 && _lastLogDate
              ? `Último alerta em ${_lastLogDate}`
              : `Status em ${todayBR()}`,
          sparkline: buildSparkline(
            logs.filter((l: any) => l.action === 'DELETE'),
            'created_at',
            null
          ),
          value: count !== null ? String(deletes) : '---',
          icon: AlertCircle,
          color: '#ef4444',
          progress: count ? (deletes / count) * 100 : 0,
          change: deletes > 0 ? 'Exclusões detectadas' : 'Estável',
          periodLabel: 'High Severity',
          trend: deletes > 0 ? ('down' as const) : ('up' as const),
        },
        {
          label: 'Cobertura Global',
          subtitle: 'Monitoramento em tempo real',
          sparkline: buildSparkline(logs, 'created_at', null),
          value: '100%',
          icon: CheckCircle2,
          color: '#10b981',
          progress: 100,
          change: 'Todos os módulos ativos',
          trend: 'neutral' as const,
          periodLabel: 'Real-time Sync',
        },
      ],
      totalCount: count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

/**
 * Governança: Perfis de Usuário
 */
export const perfisUsuario: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 25
) => {
  const columns = [
    { header: 'Colaborador', accessor: 'nome' },
    { header: 'Cargo/Função', accessor: 'cargo' },
    { header: 'Status', accessor: 'status' },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    const today = new Date();
    today.setHours(0, 0, 0, 0);

    const [usersRes, acessosRes, tenantRes] = await Promise.all([
      withTimeout(
        supabase
          .from('perfis_usuario')
          .select('*', { count: 'exact' })
          .eq('tenant_id', tenantId)
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('audit_logs')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenantId)
          .gte('created_at', today.toISOString()) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('tenants')
          .select('plano, max_usuarios')
          .eq('id', tenantId)
          .single() as unknown as Promise<any>
      ),
    ]);

    if (usersRes.error) {
      throw usersRes.error;
    }

    const users = usersRes.data || [];
    const count = usersRes.count || 0;
    const acessosHoje = acessosRes.count || 0;
    const plano = tenantRes.data?.plano || '---';
    const maxUsuarios = tenantRes.data?.max_usuarios || 25;

    return {
      data: users.map((u: any) => ({
        id: u.id,
        nome: u.nome,
        cargo: u.cargo || '---',
        status: u.ativo ? 'Ativo' : 'Inativo',
      })),
      columns,
      totalCount: count,
      stats: [
        {
          label: 'Total Equipe',
          subtitle: `Inventário em ${todayBR()}`,
          sparkline: buildSparkline(users, 'created_at', null),
          value: count > 0 ? count : '---',
          change: count > 0 ? 'Usuários cadastrados' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Acessos Hoje',
          subtitle: `Em ${todayBR()}`,
          sparkline: buildSparkline(users, 'created_at', null),
          value: acessosHoje > 0 ? acessosHoje : '0',
          change: acessosHoje > 0 ? 'Atividades registradas' : 'Nenhuma atividade',
          trend: 'neutral' as const,
        },
        {
          label: 'Licenças Ativas',
          subtitle: `Plano ativo em ${todayBR()}`,
          sparkline: buildSparkline(users, 'created_at', null),
          value: count > 0 ? `${count}/${maxUsuarios}` : '---',
          change: plano !== '---' ? `Plano ${plano}` : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Grupos de Segurança',
          subtitle: 'Integração pendente',
          sparkline: buildSparkline(users, 'created_at', null),
          value: '---',
          change: 'Integração pendente',
          trend: 'neutral' as const,
        },
      ],
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

/**
 * Governança: Admin Intelligence Overview
 */
export const adminOverview: ReportHandler = async (tenantId, fazendaId) => {
  const mockData = {
    data: [],
    columns: [
      { header: 'Ação', accessor: 'action' },
      { header: 'Tabela', accessor: 'entity' },
      { header: 'Descrição', accessor: 'description' },
      {
        header: 'Data / Hora',
        accessor: (row: any) =>
          row.created_at ? new Date(row.created_at).toLocaleString('pt-BR') : 'N/A',
      },
    ],
    stats: [],
    totalCount: 2,
  };

  try {
    const [userRes, tenantRes, logsRes] = await Promise.all([
      // Só os usuários DESTE tenant (a contagem anterior somava todos os usuários visíveis).
      supabase.from('profiles_view').select('id, mfa_enabled').eq('tenant_id', tenantId),
      supabase.from('tenants').select('plano').eq('id', tenantId).maybeSingle(),
      supabase
        .from('audit_logs')
        .select('id, action, entity, description, created_at, user_email', { count: 'exact' })
        .eq('tenant_id', tenantId)
        .order('created_at', { ascending: false })
        .limit(20),
    ]);

    const usuarios = userRes.data || [];
    const userCount = usuarios.length;
    const comMfa = usuarios.filter((u: any) => u.mfa_enabled).length;
    const coberturaMfa = userCount > 0 ? Math.round((comMfa / userCount) * 100) : 0;

    // Limite e nome do plano reais (antes: "/25" e "Plano Enterprise" fixos no texto).
    const planoNome: string = (tenantRes.data as any)?.plano || '';
    let limiteUsuarios = 0;
    if (planoNome) {
      const { data: plano } = await supabase
        .from('saas_plans')
        .select('users_limit')
        .eq('name', planoNome)
        .maybeSingle();
      limiteUsuarios = Number((plano as any)?.users_limit) || 0;
    }
    const _lastAdminLogDate =
      logsRes.data && logsRes.data.length > 0 ? fmtDateBR(logsRes.data[0].created_at) : null;
    const criticalEvents = (logsRes.data || []).filter(
      (l: any) => l.action === 'DELETE' || l.action === 'SECURITY_ALERT'
    ).length;

    const scoreGovernanca = Math.max(0, 100 - criticalEvents * 5);

    return {
      data: logsRes.data || [],
      stats: [
        {
          id: 'governanca',
          label: 'Score de Governança',
          subtitle: _lastAdminLogDate
            ? `Calculado em ${_lastAdminLogDate}`
            : 'Sem eventos registrados',
          sparkline: buildSparkline(logsRes.data || [], 'created_at', null),
          value: `${scoreGovernanca}%`,
          change: scoreGovernanca === 100 ? 'Nível Máximo' : 'Atenção Necessária',
          trend: scoreGovernanca >= 90 ? 'up' : 'down',
          color: 'hsl(var(--brand))',
          progress: scoreGovernanca,
        },
        {
          id: 'licencas',
          label: 'Licenças Ativas',
          subtitle: `Plano ativo em ${todayBR()}`,
          sparkline: buildSparkline(logsRes.data || [], 'created_at', null),
          value: limiteUsuarios > 0 ? `${userCount}/${limiteUsuarios}` : `${userCount}`,
          change: planoNome || 'Plano não identificado',
          trend: 'neutral' as const,
          color: '#3b82f6',
          progress: limiteUsuarios > 0 ? Math.min(100, (userCount / limiteUsuarios) * 100) : 0,
        },
        {
          id: 'alertas',
          label: 'Alertas de Segurança',
          subtitle:
            criticalEvents > 0 && _lastAdminLogDate
              ? `Último alerta em ${_lastAdminLogDate}`
              : `Status em ${todayBR()}`,
          sparkline: buildSparkline(
            (logsRes.data || []).filter(
              (l: any) => l.action === 'DELETE' || l.action === 'SECURITY_ALERT'
            ),
            'created_at',
            null
          ),
          value: criticalEvents,
          change: criticalEvents > 0 ? 'Ação Requerida' : 'Ambiente Seguro',
          trend: criticalEvents > 0 ? 'down' : 'up',
          color: criticalEvents > 0 ? '#ef4444' : '#10b981',
          progress: criticalEvents > 5 ? 30 : 100,
        },
        {
          // Substitui "Saúde Operacional 100%" (valor fixo, sem medição por trás) por um número real.
          id: 'saude',
          label: 'Usuários com 2FA',
          subtitle: `${comMfa} de ${userCount} usuário(s) com verificação em duas etapas`,
          sparkline: buildSparkline(logsRes.data || [], 'created_at', null),
          value: `${coberturaMfa}%`,
          change: coberturaMfa >= 80 ? 'Boa cobertura' : 'Ative o 2FA da equipe',
          trend: coberturaMfa >= 80 ? ('up' as const) : ('down' as const),
          color: coberturaMfa >= 80 ? '#10b981' : '#f59e0b',
          progress: coberturaMfa,
        },
      ],
      columns: mockData.columns,
      totalCount: (logsRes.data || []).length,
    };
  } catch (error) {
    console.error('[AdminOverview] Critical Failure:', error);
    return { data: [], stats: [], columns: mockData.columns, totalCount: 0 };
  }
};
