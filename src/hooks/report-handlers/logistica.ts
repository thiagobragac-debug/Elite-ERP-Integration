import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import {
  todayBR,
  monthYearBR,
  fmtDateBR,
  latestDate,
  earliestPending,
  latestPaid,
  withTimeout,
  buildSparkline,
} from '../../utils/report-utils';
import { formatDateBR } from '../../utils/date';
import {
  formatarMedidor,
  rotuloStatusOS,
  rotuloTipoOS,
  statusOS,
  unidadeMedidor,
} from '../../utils/manutencaoFrota';


/**
 * Logística: Consumo de Frotas
 */
export const consumoFrotas: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Equipamento', accessor: 'maquina' },
    { header: 'Responsável', accessor: 'operador' },
    { header: 'Leitura do medidor', accessor: 'odometro' },
    { header: 'Volume', accessor: 'litros' },
    { header: 'Custo Total', accessor: 'valor' },
    { header: 'Data', accessor: 'data' },
  ];

  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    const [frotaRes, summaryRes, maquinasRes] = await Promise.all([
      withTimeout(
        supabase
          .from('abastecimentos')
          .select('*, maquinas(nome, tipo_medidor)', { count: 'exact' })
          .match(scope)
          .order('data', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('calculate_fleet_consumption', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('maquinas')
          .select('id', { count: 'exact', head: true })
          .match(scope)
          .neq('status', 'inactive') as unknown as Promise<any>
      ),
    ]);

    if (frotaRes.error) {
      throw frotaRes.error;
    }

    const _lastFuelDate = frotaRes.data?.length > 0 ? fmtDateBR(frotaRes.data[0].data) : null;
    const totalLitros = Number(summaryRes.data?.total_litros || 0);
    const totalCusto = Number(summaryRes.data?.total_custo || 0);
    const mediaLitros = Number(summaryRes.data?.media_litros || 0);
    const frotaCount = maquinasRes.count || 0;

    return {
      data: (frotaRes.data || []).map((f: any) => ({
        id: f.id,
        maquina: (f.maquinas as any)?.nome || 'Equipamento N/A',
        // quem abasteceu e a leitura do medidor (horímetro ou hodômetro, conforme a máquina)
        operador: f.responsavel || '---',
        odometro:
          f.valor_medidor !== null && f.valor_medidor !== undefined
            ? formatarMedidor(f.valor_medidor, unidadeMedidor(f.maquinas))
            : '---',
        litros: f.litros ? `${f.litros} L` : '---',
        valor: f.valor_total ? `R$ ${Number(f.valor_total).toLocaleString()}` : '---',
        data: formatDateBR(f.data, '---'),
      })),
      columns,
      stats: [
        {
          label: 'Consumo Total (L)',
          subtitle: _lastFuelDate
            ? `Último abastecimento: ${_lastFuelDate}`
            : `Período: ${monthYearBR()}`,
          sparkline: buildSparkline(frotaRes.data || [], 'data', 'litros'),
          value: totalLitros > 0 ? `${totalLitros.toLocaleString()} L` : '---',
          change: totalLitros > 0 ? 'Total período' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Custo Operacional',
          subtitle: _lastFuelDate ? `Último em ${_lastFuelDate}` : `Período: ${monthYearBR()}`,
          sparkline: buildSparkline(frotaRes.data || [], 'data', 'valor_total'),
          value: totalCusto > 0 ? `R$ ${totalCusto.toLocaleString()}` : '---',
          change: totalCusto > 0 ? 'Total período' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Média L/Abast.',
          subtitle: _lastFuelDate ? `Média até ${_lastFuelDate}` : `Média calculada`,
          sparkline: buildSparkline(frotaRes.data || [], 'data', 'litros'),
          value: mediaLitros > 0 ? `${mediaLitros.toFixed(1)} L` : '---',
          change: mediaLitros > 0 ? 'Por abastecimento' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Frota em uso',
          subtitle: `Máquinas não baixadas em ${todayBR()}`,
          sparkline: buildSparkline(frotaRes.data || [], 'data', null),
          value: frotaCount > 0 ? `${frotaCount} veíc.` : '---',
          change: frotaCount > 0 ? 'Equipamentos' : 'Sem dados',
          trend: 'neutral' as const,
        },
      ],
      totalCount: frotaRes.count || 0,
    };
  } catch (error) {
    console.warn('[ConsumoFrotas] Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

/**
 * Logística: Manutenções de Frota
 */
export const manutencoesFrota: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Tipo', accessor: 'tipo' },
    { header: 'Descrição do Serviço', accessor: 'descricao' },
    { header: 'Status', accessor: 'status' },
    { header: 'Custo', accessor: 'valor' },
    { header: 'Data', accessor: 'data' },
  ];

  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    const [manutRes, statsRes, maquinasTotalRes, maquinasEmManutRes] = await Promise.all([
      withTimeout(
        supabase
          .from('manutencao_frota')
          .select('*, maquinas(nome)', { count: 'exact' })
          .match(scope)
          .order('data_inicio', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      // totais: soma das OS que não foram canceladas (get_manutencao_stats contava canceladas)
      withTimeout(
        supabase
          .from('manutencao_frota')
          .select('custo, status')
          .match(scope)
          .neq('status', 'cancelled')
          .limit(10000) as unknown as Promise<any>
      ),
      // frota em uso: máquinas não baixadas
      withTimeout(
        supabase
          .from('maquinas')
          .select('id', { count: 'exact', head: true })
          .match(scope)
          .neq('status', 'inactive') as unknown as Promise<any>
      ),
      // paradas: em manutenção, quebradas ou em reforma
      withTimeout(
        supabase
          .from('maquinas')
          .select('id', { count: 'exact', head: true })
          .match(scope)
          .in('status', ['maintenance', 'broken', 'reforming']) as unknown as Promise<any>
      ),
    ]);

    if (manutRes.error) {
      throw manutRes.error;
    }

    const manut = manutRes.data || [];
    const _lastMaintDate =
      manutRes.data?.length > 0 ? fmtDateBR(manutRes.data[0].data_inicio) : null;
    const totais = (statsRes.data || []) as { custo: number | null; status: string }[];
    const totalManut = totais.reduce((a, o) => a + Number(o.custo || 0), 0);
    const totalIntervencoes = totais.length;
    const custoMedio = totalIntervencoes > 0 ? totalManut / totalIntervencoes : 0;

    // Disponibilidade real: (total - em manutenção) / total * 100
    const totalMaquinas = maquinasTotalRes.count || 0;
    const emManutencao = maquinasEmManutRes.count || 0;
    const disponibilidade =
      totalMaquinas > 0
        ? `${Math.max(0, ((totalMaquinas - emManutencao) / totalMaquinas) * 100).toFixed(0)}%`
        : '---';

    return {
      data: manut.map((m: any) => ({
        id: m.id,
        maq: (m.maquinas as any)?.nome || '---',
        tipo: rotuloTipoOS(m.tipo),
        descricao: m.descricao || '---',
        status:
          statusOS(m.status) === 'completed'
            ? 'Concluída ✅'
            : statusOS(m.status) === 'cancelled'
              ? 'Cancelada'
              : `${rotuloStatusOS(m.status)} ⚙️`,
        valor: m.custo ? `R$ ${Number(m.custo).toLocaleString()}` : '---',
        data: formatDateBR(m.data_inicio, '---'),
      })),
      columns,
      stats: [
        {
          label: 'Investimento Oficina',
          subtitle: _lastMaintDate
            ? `Última manutenção: ${_lastMaintDate}`
            : `Período: ${monthYearBR()}`,
          sparkline: buildSparkline(manut, 'data_inicio', 'custo'),
          value: totalManut > 0 ? `R$ ${totalManut.toLocaleString()}` : '---',
          change: totalManut > 0 ? 'Total período' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Intervenções',
          subtitle: _lastMaintDate ? `Última em ${_lastMaintDate}` : 'Sem intervenções',
          sparkline: buildSparkline(manut, 'data_inicio', null),
          value: totalIntervencoes > 0 ? totalIntervencoes : '---',
          change: totalIntervencoes > 0 ? 'Total registradas' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Custo Médio / OS',
          subtitle: _lastMaintDate
            ? `Base: manutenção de ${_lastMaintDate}`
            : `Média em ${monthYearBR()}`,
          sparkline: buildSparkline(manut, 'data_inicio', 'custo'),
          value: custoMedio > 0 ? `R$ ${custoMedio.toLocaleString()}` : '---',
          change: custoMedio > 0 ? 'Por intervenção' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Disponibilidade Frota',
          subtitle: _lastMaintDate
            ? `Atualizado em ${_lastMaintDate}`
            : `Verificado em ${todayBR()}`,
          sparkline: buildSparkline(manut, 'data_inicio', null),
          value: disponibilidade,
          change: totalMaquinas > 0 ? `${emManutencao} em manutenção` : 'Sem dados',
          trend:
            disponibilidade !== '---' && parseFloat(disponibilidade) >= 85
              ? ('up' as const)
              : ('neutral' as const),
        },
      ],
      totalCount: manutRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

/**
 * Logística: Inventário de Suprimentos
 */
export const suprimentosInventario: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Produto/Insumo', accessor: 'nome' },
    { header: 'Grupo/Categoria', accessor: 'categoria' },
    { header: 'Estoque Atual', accessor: 'qtd' },
    { header: 'Unidade', accessor: 'un' },
    { header: 'Custo Médio', accessor: 'valor' },
    { header: 'Estoque Mínimo', accessor: 'estoque_minimo' },
    { header: 'Valor Total', accessor: 'valor_total' },
    { header: 'Status Alerta', accessor: 'alerta' },
  ];

  try {
    // O cadastro de insumos é da empresa: listar por produtos.fazenda_id omitia insumos cadastrados em
    // outra fazenda mas estocados nesta, e produtos.estoque_atual soma todas as fazendas.
    const scope = { tenant_id: tenantId };
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    const [invRes, summaryRes, dashRes] = await Promise.all([
      withTimeout(
        supabase
          .from('produtos')
          .select('*', { count: 'exact' })
          .match(scope)
          .is('deleted_at', null)
          .eq('is_storable', true)
          .order('nome', { ascending: true })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_inventory_health', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      // Mesmo cálculo do painel do Estoque: consumo dos últimos 90 dias anualizado / capital atual.
      withTimeout(
        supabase.rpc('get_inventory_dashboard_stats', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ).catch(() => ({ data: null, error: true })),
    ]);
    const dash = dashRes?.data as { giro_anual?: number; capital_imobilizado?: number } | null;
    const capitalGiro = Number(dash?.capital_imobilizado || 0);
    const giroAnual = Number(dash?.giro_anual || 0);
    const temGiro = !!dash && capitalGiro > 0;

    if (invRes.error) {
      throw invRes.error;
    }

    let produtos = invRes.data || [];
    if (fazendaId && produtos.length > 0) {
      const { data: saldos } = await supabase
        .from('saldos_estoque')
        .select('produto_id, quantidade, depositos!inner ( fazenda_id )')
        .eq('tenant_id', tenantId)
        .eq('depositos.fazenda_id', fazendaId)
        .in(
          'produto_id',
          produtos.map((p: any) => p.id)
        );
      const porProduto: Record<string, number> = {};
      (saldos || []).forEach((s: any) => {
        porProduto[s.produto_id] = (porProduto[s.produto_id] || 0) + Number(s.quantidade || 0);
      });
      produtos = produtos.map((p: any) => ({ ...p, estoque_atual: porProduto[p.id] || 0 }));
    }
    const _lastEstDate = latestDate(produtos, 'updated_at') || latestDate(produtos, 'created_at');

    // Calcular patrimônio real a partir dos produtos retornados
    const patrimonioCalculado = produtos.reduce((acc: number, p: any) => {
      return acc + Number(p.estoque_atual || 0) * Number(p.custo_medio || 0);
    }, 0);
    const patrimonioTotal = dash
      ? capitalGiro
      : Number(summaryRes.data?.total_patrimonio || patrimonioCalculado || 0);

    // Com o painel disponível, a contagem cobre TODOS os produtos (não só a página carregada).
    const rupturaPainel = (dash as any)?.itens_ruptura;
    const itensFalta =
      rupturaPainel !== undefined && rupturaPainel !== null
        ? Number(rupturaPainel)
        : produtos.filter(
            (p: any) =>
              Number(p.estoque_minimo || 0) > 0 &&
              Number(p.estoque_atual || 0) <= Number(p.estoque_minimo || 0)
          ).length;
    const acuracidade = summaryRes.data?.acuracidade;
    const acuracidadeText = acuracidade ? `${acuracidade}%` : '---';

    return {
      data: produtos.map((i: any) => {
        const atual = Number(i.estoque_atual || 0);
        const min = Number(i.estoque_minimo || 0);
        const total = atual * Number(i.custo_medio || 0);
        return {
          id: i.id,
          nome: i.nome || '---',
          categoria: i.categoria || '---',
          qtd: atual.toLocaleString(),
          un: i.unidade_medida || 'UN',
          valor: i.custo_medio ? `R$ ${Number(i.custo_medio).toLocaleString()}` : '---',
          estoque_minimo: `${min.toLocaleString()} ${i.unidade_medida || 'UN'}`,
          valor_total: total > 0 ? `R$ ${total.toLocaleString()}` : '---',
          alerta: atual <= min && min > 0 ? 'Abaixo do Mínimo ⚠️' : 'Ideal ✅',
        };
      }),
      columns,
      stats: [
        {
          label: 'Patrimônio Estoque',
          subtitle: _lastEstDate ? `Inventário em ${_lastEstDate}` : `Inventário em ${todayBR()}`,
          sparkline:
            produtos.length > 0
              ? produtos.map((p: any, i: number) => ({
                  value: Number(
                    (Number(p.estoque_atual || 0) * Number(p.custo_medio || 0)).toFixed(2)
                  ),
                  label: `P${i + 1}`,
                }))
              : [],
          value: patrimonioTotal > 0 ? `R$ ${patrimonioTotal.toLocaleString()}` : '---',
          change: patrimonioTotal > 0 ? 'Valor total' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Itens Abaixo Mínimo',
          subtitle: `Status em ${todayBR()}`,
          sparkline:
            produtos.length > 0
              ? produtos.map((p: any, i: number) => ({
                  value: Number(p.estoque_atual || 0),
                  label: `I${i + 1}`,
                }))
              : [],
          value: itensFalta > 0 ? itensFalta : produtos.length > 0 ? '0' : '---',
          change: itensFalta > 0 ? 'Atenção necessária' : 'Estoque OK',
          trend: itensFalta > 0 ? ('down' as const) : ('up' as const),
        },
        {
          label: 'Acuracidade',
          subtitle: _lastEstDate ? `Auditado em ${_lastEstDate}` : `Calculada em ${todayBR()}`,
          sparkline:
            produtos.length > 0
              ? produtos.map((p: any, i: number) => ({
                  value: Number(p.estoque_atual || 0),
                  label: `I${i + 1}`,
                }))
              : [],
          value: acuracidadeText,
          change: acuracidade ? 'Inventário auditado' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Giro de Estoque',
          subtitle: 'Consumo dos últimos 90 dias anualizado',
          sparkline:
            produtos.length > 0
              ? produtos.map((p: any, i: number) => ({
                  value: Number(p.estoque_atual || 0),
                  label: `I${i + 1}`,
                }))
              : [],
          value: temGiro ? `${giroAnual.toFixed(1)}x` : '---',
          change: !dash
            ? 'Indisponível agora'
            : !temGiro
              ? 'Sem estoque valorizado'
              : giroAnual > 0
                ? `Estoque gira a cada ${Math.max(1, Math.round(365 / giroAnual))} dia(s)`
                : 'Sem consumo em 90 dias',
          trend: temGiro && giroAnual >= 1 ? ('up' as const) : ('neutral' as const),
        },
      ],
      totalCount: invRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

/**
 * Logística: Pedidos de Compra
 */
export const pedidosCompra: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Nº Pedido', accessor: 'codigo' },
    { header: 'Fornecedor', accessor: 'forn' },
    { header: 'Solicitante', accessor: 'solicitante' },
    { header: 'Data Emissão', accessor: 'data' },
    { header: 'Previsão Entrega', accessor: 'previsao' },
    { header: 'Valor Total', accessor: 'total' },
    { header: 'Status Pedido', accessor: 'status' },
  ];

  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    const [comprasRes, summaryRes] = await Promise.all([
      withTimeout(
        supabase
          .from('pedidos_compra')
          .select('*, fornecedores:parceiros(nome)', { count: 'exact' })
          .match(scope)
          .order('created_at', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_purchase_summary', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
    ]);

    if (comprasRes.error) {
      throw comprasRes.error;
    }

    const compras = comprasRes.data || [];
    const _lastOrderDate = compras.length > 0 ? fmtDateBR(compras[0].created_at) : null;
    const totalCompras = Number(summaryRes.data?.total_compras || 0);
    const pedidosPendentes = Number(summaryRes.data?.pedidos_pendentes || 0);
    const mediaPedido = Number(summaryRes.data?.media_pedido || 0);

    // Saving real = soma de (cotacao_estimada - valor_real) dos pedidos concluídos
    const savingCalculado = compras
      .filter((c: any) => c.status === 'concluido' || c.status === 'aprovado')
      .reduce((acc: number, c: any) => {
        const estimado = Number(c.valor_estimado || 0);
        const real = Number(c.valor_total || 0);
        return acc + Math.max(0, estimado - real);
      }, 0);

    return {
      data: compras.map((c: any) => ({
        id: c.id,
        codigo: c.codigo || `#PED-${c.id.substring(0, 8).toUpperCase()}`,
        forn: (c.fornecedores as any)?.nome || '---',
        solicitante: c.solicitante || '---',
        data: new Date(c.created_at).toLocaleDateString('pt-BR'),
        previsao: c.data_previsao_entrega
          ? new Date(c.data_previsao_entrega).toLocaleDateString('pt-BR')
          : '---',
        total: `R$ ${Number(c.valor_total || 0).toLocaleString()}`,
        status:
          c.status === 'aprovado'
            ? 'Aprovado 🟢'
            : c.status === 'pendente'
              ? 'Pendente 🟡'
              : c.status === 'concluido'
                ? 'Concluído ✅'
                : c.status === 'cancelado'
                  ? 'Cancelado ❌'
                  : `${c.status || 'Rascunho'} ⚪`,
      })),
      columns,
      stats: [
        {
          label: 'Volume Compras',
          subtitle: _lastOrderDate
            ? `Último pedido em ${_lastOrderDate}`
            : `Período: ${monthYearBR()}`,
          sparkline: buildSparkline(compras, 'created_at', 'valor_total'),
          value: totalCompras > 0 ? `R$ ${totalCompras.toLocaleString()}` : '---',
          change: totalCompras > 0 ? 'Total período' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Pedidos Pendentes',
          subtitle: _lastOrderDate ? `Pedidos até ${_lastOrderDate}` : `Status em ${todayBR()}`,
          sparkline: buildSparkline(compras, 'created_at', null),
          value:
            pedidosPendentes > 0
              ? pedidosPendentes
              : compras.filter((c: any) => c.status === 'pendente').length || '---',
          change: 'Aguardando aprovação',
          trend: 'neutral' as const,
        },
        {
          label: 'Média / Pedido',
          subtitle: _lastOrderDate
            ? `Base: pedidos até ${_lastOrderDate}`
            : `Média em ${monthYearBR()}`,
          sparkline: buildSparkline(compras, 'created_at', 'valor_total'),
          value: mediaPedido > 0 ? `R$ ${mediaPedido.toLocaleString()}` : '---',
          change: mediaPedido > 0 ? 'Por pedido' : 'Sem dados',
          trend: 'neutral' as const,
        },
        {
          label: 'Saving Estimado',
          subtitle: _lastOrderDate
            ? `Calculado até ${_lastOrderDate}`
            : `Calculado em ${todayBR()}`,
          sparkline: buildSparkline(compras, 'created_at', 'valor_total'),
          value: savingCalculado > 0 ? `R$ ${savingCalculado.toLocaleString()}` : 'R$ 0',
          change: savingCalculado > 0 ? 'Economia negociada' : 'Sem dados',
          trend: savingCalculado > 0 ? ('up' as const) : ('neutral' as const),
        },
      ],
      totalCount: comprasRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};
