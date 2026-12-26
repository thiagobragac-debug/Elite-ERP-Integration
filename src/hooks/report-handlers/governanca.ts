import { quantia } from '../../utils/format';
import { concordar } from '../../lib/concordar';
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { Activity, AlertCircle, CheckCircle2 } from 'lucide-react';
import { todayBR, fmtDateBR, withTimeout, FALHA_AO_CARREGAR } from '../../utils/report-utils';
import { cartao, comFalhas, num } from './base';
import { parseLocalDate } from '../../utils/zootecnia';

const ACOES: Record<string, string> = {
  INSERT: 'Inclusão',
  UPDATE: 'Alteração',
  DELETE: 'Exclusão',
};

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
    { header: 'Ação', accessor: (row: any) => ACOES[row.action] ?? row.action },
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

    // os mesmos filtros valem para a lista e para as contagens dos cartões
    const filtros: ((q: any) => any)[] = [];
    const filtrar = <Q>(q: Q): Q => filtros.reduce((atual, f) => f(atual), q as any);
    const lista = supabase
      .from('audit_logs')
      .select(
        'id, action, entity, entity_id, description, created_at, user_id, user_email, old_data, new_data',
        { count: 'exact' }
      )
      .eq('tenant_id', tenantId)
      .order('created_at', { ascending: false })
      .order('id')
      .range(from, to);

    if (filters.action && filters.action !== 'ALL') {
      filtros.push((q) => q.eq('action', filters.action));
    }
    if (filters.module && filters.module !== 'ALL') {
      filtros.push((q) => q.eq('entity', filters.module));
    }
    const autor = String(filters.user ?? '')
      .replace(/[,()%*\\"]/g, ' ')
      .trim();
    if (autor) {
      // quem saiu da empresa não está mais nos perfis: o e-mail guardado no próprio registro também vale
      const { data: perfis, error: erroPerfis } = await supabase
        .from('profiles')
        .select('id')
        .eq('tenant_id', tenantId)
        .or(`full_name.ilike.%${autor}%,email.ilike.%${autor}%`)
        .limit(200);
      if (erroPerfis) {
        throw erroPerfis;
      }
      const ids = (perfis || []).map((p) => p.id);
      const doAutor = [
        `user_email.ilike.%${autor}%`,
        ...(ids.length > 0 ? [`user_id.in.(${ids.join(',')})`] : []),
      ].join(',');
      filtros.push((q) => q.or(doAutor));
    }
    if (filters.dateStart) {
      // o dia é o de Brasília: sem o fuso, o que aconteceu das 21h à meia-noite trocava de dia
      const inicio = `${String(filters.dateStart).slice(0, 10)}T00:00:00-03:00`;
      filtros.push((q) => q.gte('created_at', inicio));
    }
    if (filters.dateEnd) {
      // dia inteiro: sem isto o último dia do período ficava de fora
      const fim = `${String(filters.dateEnd).slice(0, 10)}T23:59:59.999-03:00`;
      filtros.push((q) => q.lte('created_at', fim));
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
        filtros.push((q) => q.or(clausulas.join(',')));
      }
    }

    const contar = (acao: string) =>
      filtrar(
        supabase
          .from('audit_logs')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenantId)
          .eq('action', acao)
      );
    const [{ data, count, error }, inclusoes, alteracoes, exclusoes] = await Promise.all([
      filtrar(lista),
      contar('INSERT'),
      contar('UPDATE'),
      contar('DELETE'),
    ]);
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
      const peso = reg.peso != null ? `${quantia(reg.peso)} kg` : null;
      const dia = parseLocalDate(reg.data_pesagem)?.toLocaleDateString('pt-BR');
      const partes = [brinco ? `#${brinco}` : null, peso, dia ? `em ${dia}` : null].filter(Boolean);
      return partes.length > 0 ? `${verbo}: ${partes.join(' · ')}` : l.description || verbo;
    };

    // Autor real: nome do perfil, senão o e-mail gravado no log; sem usuário é rotina do sistema.
    const autorIds = [...new Set(logs.map((l: any) => l.user_id).filter(Boolean))] as string[];
    const nomePorUsuario = new Map<string, string>();
    if (autorIds.length > 0) {
      const { data: perfis } = await supabase
        .from('profiles')
        .select('id, full_name')
        .in('id', autorIds);
      (perfis || []).forEach(
        (p: any) => p.full_name && nomePorUsuario.set(p.id, String(p.full_name))
      );
    }

    const relatorio = {
      data: logs.map((l) => ({
        id: l.id,
        table_name: l.entity,
        action: l.action,
        timestamp: l.created_at,
        user_name: nomePorUsuario.get((l as any).user_id) || (l as any).user_email || 'Sistema',
        description: descricaoDe(l),
        old_data: l.old_data,
        new_data: l.new_data,
        entity_id: l.entity_id,
        animal_brinco:
          l.entity === 'pesagens' ? (brincoPorAnimal.get(registroDe(l).animal_id) ?? null) : null,
      })),
      columns,
      stats: [
        cartao('Registros', num(count), 'No período e nos filtros escolhidos'),
        cartao('Inclusões', num(inclusoes.count), 'Cadastros e lançamentos novos'),
        cartao('Alterações', num(alteracoes.count), 'Registros que mudaram'),
        cartao('Exclusões', num(exclusoes.count), 'Registros apagados'),
        // com filtro o número é um recorte; o histórico é o da organização inteira
      ].map((c) => ({ ...c, semHistorico: filtros.length > 0 })),
      totalCount: count || 0,
    };
    return comFalhas(relatorio, [
      { falhou: inclusoes.error, oQue: 'as inclusões', cartoes: ['Inclusões'] },
      { falhou: alteracoes.error, oQue: 'as alterações', cartoes: ['Alterações'] },
      { falhou: exclusoes.error, oQue: 'as exclusões', cartoes: ['Exclusões'] },
    ]);
  } catch (error: any) {
    console.error('[auditoria]', error);
    return { data: [], stats: [], columns, totalCount: 0, error: FALHA_AO_CARREGAR };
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
    // ADM-12: só fatos com consulta rastreável (sem nota inventada). "Sem acesso há 60 dias" usa o último login.
    const limite60 = new Date(Date.now() - 60 * 24 * 3600 * 1000).toISOString();
    const sb = supabase as any; // profiles_view tem colunas que o arquivo de tipos ainda não conhece
    const [userRes, tenantRes, logsRes, pendRes] = await Promise.all([
      sb
        .from('profiles_view')
        .select('id, mfa_enabled, ultimo_acesso, status')
        .eq('tenant_id', tenantId),
      supabase.from('tenants').select('plano').eq('id', tenantId).maybeSingle(),
      supabase
        .from('audit_logs')
        .select('id, action, entity, description, created_at, user_email', { count: 'exact' })
        .eq('tenant_id', tenantId)
        .order('created_at', { ascending: false })
        .limit(20),
      supabase
        .from('approval_queue')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', tenantId)
        .eq('status', 'pending'),
    ]);

    const usuarios = ((userRes.data || []) as any[]).filter((u) => u.status !== 'inactive');
    const userCount = usuarios.length;
    const comMfa = usuarios.filter((u: any) => u.mfa_enabled).length;
    const coberturaMfa = userCount > 0 ? Math.round((comMfa / userCount) * 100) : 0;
    const semAcesso = usuarios.filter(
      (u: any) => !u.ultimo_acesso || String(u.ultimo_acesso) < limite60
    ).length;
    const pendentes = pendRes.count ?? 0;

    // Limite e nome do plano reais.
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

    return {
      data: logsRes.data || [],
      stats: [
        {
          id: 'pendencias',
          label: 'Aprovações pendentes',
          subtitle: 'Itens aguardando decisão na Central de Aprovações',
          sparkline: [],
          value: pendentes,
          change: pendentes > 0 ? 'Aguardando decisão' : 'Nada pendente',
          trend: pendentes > 0 ? ('down' as const) : ('up' as const),
          color: pendentes > 0 ? '#f59e0b' : '#10b981',
          progress: pendentes > 0 ? 50 : 100,
        },
        {
          id: 'licencas',
          label: 'Usuários ativos',
          subtitle:
            limiteUsuarios > 0 ? 'Contra o limite do plano' : 'Plano sem limite de usuários',
          sparkline: [],
          value: limiteUsuarios > 0 ? `${userCount}/${limiteUsuarios}` : `${userCount}`,
          change: planoNome || 'Plano não identificado',
          trend: 'neutral' as const,
          color: '#3b82f6',
          progress: limiteUsuarios > 0 ? Math.min(100, (userCount / limiteUsuarios) * 100) : 0,
        },
        {
          id: 'alertas',
          label: 'Sem acesso há 60 dias',
          subtitle: 'Usuários ativos que não entram: revise o acesso',
          sparkline: [],
          value: semAcesso,
          change: semAcesso > 0 ? 'Revise em Usuários' : 'Todos ativos',
          trend: semAcesso > 0 ? ('down' as const) : ('up' as const),
          color: semAcesso > 0 ? '#f59e0b' : '#10b981',
          progress: userCount > 0 ? Math.round(((userCount - semAcesso) / userCount) * 100) : 100,
        },
        {
          id: 'saude',
          label: 'Usuários com 2FA',
          subtitle: concordar(
            `${comMfa} de ${userCount} usuário(s) com verificação em duas etapas`
          ),
          sparkline: [],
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
    return {
      data: [],
      stats: [],
      columns: mockData.columns,
      totalCount: 0,
      error: FALHA_AO_CARREGAR,
    };
  }
};
