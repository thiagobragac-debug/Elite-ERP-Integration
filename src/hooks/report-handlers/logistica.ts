import { supabase } from '../../lib/supabase';
import { fetchAllRows, lerTudo } from '../../utils/supabasePaging';
import type { ReportHandler } from '../../types/reports';
import {
  todayBR,
  monthYearBR,
  fmtDateBR,
  latestDate,
  withTimeout,
  buildSparkline,
} from '../../utils/report-utils';
import { formatDateBR, hojeMaisDiasBrasilia } from '../../utils/date';
import {
  descreveIntervalo,
  descreveProxima,
  type ItemPlano,
  formatarMedidor,
  rotuloStatusOS,
  rotuloTipoOS,
  statusOS,
  unidadeMedidor,
} from '../../utils/manutencaoFrota';
import { trechosDeConsumo } from '../../pages/Fleet/utils/consumo';

/**
 * Logística: Consumo de Frotas
 */
export const consumoFrotas: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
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
    // FRO-17: lista e totais olham o mesmo período.
    const ini = filters.dateStart ? String(filters.dateStart).slice(0, 10) : '1900-01-01';
    const fim = filters.dateEnd ? String(filters.dateEnd).slice(0, 10) : '2999-12-31';

    const [frotaRes, summaryRes, maquinasRes] = await Promise.all([
      withTimeout(
        supabase
          .from('abastecimentos')
          .select('*, maquinas(nome, tipo_medidor)', { count: 'exact' })
          .match(scope)
          .gte('data', ini)
          .lte('data', fim)
          .order('data', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        fetchAllRows<{ litros: number | null; valor_total: number | null }>((de, ate) =>
          supabase
            .from('abastecimentos')
            .select('litros, valor_total')
            .match(scope)
            .gte('data', ini)
            .lte('data', fim)
            .order('id')
            .range(de, ate)
        )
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
    const totalLitros = summaryRes.reduce((t, l) => t + Number(l.litros || 0), 0);
    const totalCusto = summaryRes.reduce((t, l) => t + Number(l.valor_total || 0), 0);
    const mediaLitros = summaryRes.length > 0 ? totalLitros / summaryRes.length : 0;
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
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

/**
 * Logística: Manutenções de Frota
 */
export const manutencoesFrota: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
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
    const ini = filters.dateStart ? String(filters.dateStart).slice(0, 10) : '1900-01-01';
    const fim = filters.dateEnd ? String(filters.dateEnd).slice(0, 10) : '2999-12-31';

    const [manutRes, statsRes, maquinasTotalRes, maquinasEmManutRes] = await Promise.all([
      withTimeout(
        supabase
          .from('manutencao_frota')
          .select('*, maquinas(nome)', { count: 'exact' })
          .match(scope)
          .gte('data_inicio', ini)
          .lte('data_inicio', fim)
          .order('data_inicio', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      // totais: soma das OS que não foram canceladas (get_manutencao_stats contava canceladas)
      withTimeout(
        lerTudo<any>(
          supabase
            .from('manutencao_frota')
            .select('custo, status')
            .match(scope)
            .gte('data_inicio', ini)
            .lte('data_inicio', fim)
            .neq('status', 'cancelled')
            .order('id')
        ) as Promise<any>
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
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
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
      const { data: saldos, error: erroSaldos } = await lerTudo<any>(
        supabase
          .from('saldos_estoque')
          .select('produto_id, quantidade, depositos!inner ( fazenda_id )')
          .eq('tenant_id', tenantId)
          .eq('depositos.fazenda_id', fazendaId)
          .in(
            'produto_id',
            produtos.map((p: any) => p.id)
          )
          .order('produto_id')
          .order('deposito_id')
      );
      if (erroSaldos) {
        throw erroSaldos;
      }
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
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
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
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

// ─────────────────────────────────────────────────────────────────────────────────────────────
// Frota: TCO, eficiência do diesel por operador e plano preventivo
// ─────────────────────────────────────────────────────────────────────────────────────────────

const brlN = (n: number) =>
  Number(n || 0).toLocaleString('pt-BR', {
    style: 'currency',
    currency: 'BRL',
    maximumFractionDigits: 0,
  });
const numN = (n: number, d = 1) =>
  Number(n || 0).toLocaleString('pt-BR', { maximumFractionDigits: d });

/**
 * Frota: TCO por máquina (últimos 12 meses) — combustível + manutenção + depreciação, e o custo
 * por hora/km sobre o uso medido nos abastecimentos (visão vw_frota_custo_maquina).
 */
export const tcoFrota: ReportHandler = async (tenantId, fazendaId, page = 1, pageSize = 20) => {
  const columns = [
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Combustível', accessor: 'combustivel' },
    { header: 'Manutenção', accessor: 'manutencao' },
    { header: 'Peças do estoque', accessor: 'insumos' },
    { header: 'Depreciação pelo uso', accessor: 'depreciacao' },
    { header: 'Notas apropriadas', accessor: 'notas' },
    { header: 'Custo total', accessor: 'total' },
    { header: 'Uso medido', accessor: 'uso' },
    { header: 'Custo por hora/km', accessor: 'unitario' },
  ];
  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    // FRO-01: custo realizado em 12 meses; sem a visão nova no banco, usa a antiga (só o trecho medido)
    let visao = 'vw_frota_custo_realizado';
    const consultar = () =>
      withTimeout(
        supabase
          .from(visao as any)
          .select('*', { count: 'exact' })
          .match(scope)
          .neq('maquina_status', 'inactive')
          .order('custo_total', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ) as Promise<any>;
    let res: any = await consultar();
    if (res.error && ['42P01', 'PGRST205'].includes(res.error.code)) {
      visao = 'vw_frota_custo_maquina';
      res = await consultar();
    }
    if (res.error) {
      throw res.error;
    }
    const all: any = await withTimeout(
      lerTudo<any>(
        (supabase as any)
          .from(visao)
          .select('maquina_nome, combustivel, manutencao, depreciacao, custo_total')
          .match(scope)
          .neq('maquina_status', 'inactive')
          .order('maquina_id')
      ) as Promise<any>
    );
    if (all.error) {
      throw all.error;
    }
    const linhas = (all.data || []) as any[];
    const soma = (k: string) => linhas.reduce((a, l) => a + Number(l[k] || 0), 0);
    const maisCara = [...linhas].sort((a, b) => Number(b.custo_total) - Number(a.custo_total))[0];

    return {
      data: (res.data || []).map((m: any) => ({
        id: m.maquina_id,
        maq: m.maquina_nome,
        combustivel: brlN(m.combustivel),
        manutencao: brlN(m.manutencao),
        insumos: brlN(m.insumos_estoque),
        depreciacao: brlN(m.depreciacao),
        notas: brlN(m.despesas_notas),
        total: brlN(m.custo_total),
        uso: m.uso ? `${numN(m.uso)} ${m.usa_km ? 'km' : 'h'}` : 'Sem 2 leituras',
        unitario:
          m.custo_por_unidade !== null && m.custo_por_unidade !== undefined
            ? `${Number(m.custo_por_unidade).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}/${m.usa_km ? 'km' : 'h'}`
            : '—',
      })),
      columns,
      stats: [
        {
          label: 'Custo total da frota',
          subtitle:
            visao === 'vw_frota_custo_realizado'
              ? 'Realizado nos últimos 12 meses'
              : 'Entre a 1ª e a última leitura (12 meses)',
          sparkline: [],
          value: soma('custo_total') > 0 ? brlN(soma('custo_total')) : '---',
          change: `${linhas.length} máquinas`,
          trend: 'neutral' as const,
        },
        {
          label: 'Combustível',
          subtitle: 'Abastecimentos do período',
          sparkline: [],
          value: soma('combustivel') > 0 ? brlN(soma('combustivel')) : '---',
          change: 'Soma dos abastecimentos',
          trend: 'neutral' as const,
        },
        {
          label: 'Manutenção',
          subtitle: 'OS do período, sem canceladas',
          sparkline: [],
          value: soma('manutencao') > 0 ? brlN(soma('manutencao')) : '---',
          change: 'Peças + serviços + mão de obra',
          trend: 'neutral' as const,
        },
        {
          label: 'Maior custo',
          subtitle: 'Máquina mais cara do período',
          sparkline: [],
          value: maisCara ? maisCara.maquina_nome : '---',
          change: maisCara ? brlN(maisCara.custo_total) : 'Sem dados',
          trend: 'neutral' as const,
        },
      ],
      totalCount: res.count || 0,
    };
  } catch (error) {
    console.warn('[TCOFrota] Error:', error);
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

/**
 * Frota: plano de manutenção preventiva — cada serviço do plano, quanto falta e a situação
 * (vencida / vence em breve / em dia), calculada no servidor.
 */
export const planoPreventivoFrota: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Serviço', accessor: 'servico' },
    { header: 'Intervalo', accessor: 'intervalo' },
    { header: 'Última realização', accessor: 'ultima' },
    { header: 'Próxima', accessor: 'proxima' },
    { header: 'Situação', accessor: 'situacao' },
  ];
  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const res: any = await withTimeout(
      lerTudo<any>(
        supabase
          .from('vw_frota_plano_preventivo')
          .select('*')
          .match(scope)
          .eq('ativo', true)
          .neq('maquina_status', 'inactive')
          .order('id')
      ) as Promise<any>
    );
    if (res.error) {
      throw res.error;
    }
    const ordem: Record<string, number> = { VENCIDA: 0, PROXIMA: 1, EM_DIA: 2 };
    const itens = ((res.data || []) as ItemPlano[]).sort(
      (a, b) =>
        ordem[a.situacao] - ordem[b.situacao] ||
        a.maquina_nome.localeCompare(b.maquina_nome) ||
        a.descricao.localeCompare(b.descricao)
    );
    const cont = (s: string) => itens.filter((i) => i.situacao === s).length;
    const pagina = itens.slice((page - 1) * pageSize, page * pageSize);
    const rotulo: Record<string, string> = {
      VENCIDA: 'Vencida 🔴',
      PROXIMA: 'Vence em breve 🟡',
      EM_DIA: 'Em dia 🟢',
    };

    return {
      data: pagina.map((i) => ({
        id: i.id,
        maq: i.maquina_nome,
        servico: i.descricao,
        intervalo: descreveIntervalo(i),
        ultima: `${formatarMedidor(i.ultimo_medidor, i.usa_km ? 'km' : 'h')}${i.ultima_data ? ` · ${formatDateBR(i.ultima_data)}` : ''}`,
        proxima: descreveProxima(i) || '—',
        situacao: i.os_aberta_id ? `${rotulo[i.situacao]} · OS em andamento` : rotulo[i.situacao],
      })),
      columns,
      stats: [
        {
          label: 'Vencidas',
          subtitle: 'Serviços além do intervalo',
          sparkline: [],
          value: cont('VENCIDA'),
          change: cont('VENCIDA') > 0 ? 'Pedem OS' : 'Nenhuma',
          trend: cont('VENCIDA') > 0 ? ('down' as const) : ('up' as const),
        },
        {
          label: 'Vencem em breve',
          subtitle: 'Faltam 10% do intervalo ou menos',
          sparkline: [],
          value: cont('PROXIMA'),
          change: 'Planejar a parada',
          trend: 'neutral' as const,
        },
        {
          label: 'Em dia',
          subtitle: 'Serviços dentro do intervalo',
          sparkline: [],
          value: cont('EM_DIA'),
          change: `${itens.length} serviços no plano`,
          trend: 'neutral' as const,
        },
        {
          label: 'Máquinas com serviço vencido',
          subtitle: 'Distintas',
          sparkline: [],
          value: new Set(itens.filter((i) => i.situacao === 'VENCIDA').map((i) => i.maquina_id))
            .size,
          change: 'Risco de quebra',
          trend: 'neutral' as const,
        },
      ],
      totalCount: itens.length,
    };
  } catch (error) {
    console.warn('[PlanoPreventivoFrota] Error:', error);
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

/**
 * Frota: eficiência do diesel por operador e máquina. Só entram medições "de tanque cheio a tanque
 * cheio": abastecimento com tanque cheio, o anterior da mesma máquina também com tanque cheio, e
 * leitura do medidor maior que a anterior. Sem isso o consumo calculado seria ficção.
 */
export const eficienciaDiesel: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Responsável', accessor: 'resp' },
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Medições', accessor: 'n' },
    { header: 'Consumo médio', accessor: 'consumo' },
    { header: 'Meta', accessor: 'meta' },
    { header: 'Desvio', accessor: 'desvio' },
  ];
  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const desde = hojeMaisDiasBrasilia(-365);
    const res: any = await withTimeout(
      lerTudo<any>(
        supabase
          .from('abastecimentos')
          .select(
            'id, maquina_id, data, litros, valor_medidor, tanque_cheio, responsavel, created_at, maquinas(nome, tipo_medidor, consumo_estimado)'
          )
          .match(scope)
          .gte('data', desde)
          .order('data', { ascending: true })
          .order('id')
      ) as Promise<any>
    );
    if (res.error) {
      throw res.error;
    }
    const porMaquina = new Map<string, any[]>();
    (res.data || []).forEach((a: any) => {
      const l = porMaquina.get(a.maquina_id) || [];
      l.push(a);
      porMaquina.set(a.maquina_id, l);
    });

    type Agg = {
      resp: string;
      maq: string;
      km: boolean;
      meta: number;
      n: number;
      litros: number;
      uso: number;
    };
    const agg = new Map<string, Agg>();
    // Mesma regra da tela de Abastecimentos (utils/consumo.ts): tanque cheio a tanque cheio, com os
    // litros dos parciais do intervalo; o trecho é do responsável que fechou o tanque.
    porMaquina.forEach((lista) => {
      const km = unidadeMedidor(lista[0]?.maquinas) === 'km';
      trechosDeConsumo(lista, km).forEach((t) => {
        const resp = (t.responsavel || '').trim() || 'Sem responsável informado';
        const chave = `${resp}|${lista[0].maquina_id}`;
        const a: Agg = agg.get(chave) || {
          resp,
          maq: lista[0].maquinas?.nome || '—',
          km,
          meta: Number(lista[0].maquinas?.consumo_estimado || 0),
          n: 0,
          litros: 0,
          uso: 0,
        };
        a.n += 1;
        a.litros += t.litros;
        a.uso += t.distancia;
        agg.set(chave, a);
      });
    });

    const linhas = [...agg.values()].map((a) => {
      const consumo = a.km ? a.uso / a.litros : a.litros / a.uso; // km/L ou L/h
      // desvio: positivo = pior (gasta mais em horas / roda menos por litro em km)
      const desvio =
        a.meta > 0
          ? (a.km ? (a.meta - consumo) / a.meta : (consumo - a.meta) / a.meta) * 100
          : null;
      return { ...a, consumo, desvio };
    });
    linhas.sort((x, y) => (y.desvio ?? -999) - (x.desvio ?? -999));
    const pagina = linhas.slice((page - 1) * pageSize, page * pageSize);
    const comMeta = linhas.filter((l) => l.desvio !== null);
    const acima = comMeta.filter((l) => (l.desvio as number) > 10).length;
    const medicoes = linhas.reduce((s, l) => s + l.n, 0);

    return {
      data: pagina.map((l, i) => ({
        id: `${l.resp}-${l.maq}-${i}`,
        resp: l.resp,
        maq: l.maq,
        n: String(l.n),
        consumo: `${numN(l.consumo, 2)} ${l.km ? 'km/L' : 'L/h'}`,
        meta: l.meta > 0 ? `${numN(l.meta, 2)} ${l.km ? 'km/L' : 'L/h'}` : 'Sem meta',
        desvio:
          l.desvio === null
            ? '—'
            : `${l.desvio > 0 ? '+' : ''}${numN(l.desvio)}%${l.desvio > 10 ? ' 🔴' : l.desvio < -10 ? ' 🟢' : ''}`,
      })),
      columns,
      stats: [
        {
          label: 'Medições válidas',
          subtitle: 'Tanque cheio a tanque cheio, 12 meses',
          sparkline: [],
          value: medicoes > 0 ? medicoes : '---',
          change:
            medicoes > 0
              ? `${linhas.length} combinações operador × máquina`
              : 'Marque "tanque cheio" nos abastecimentos',
          trend: 'neutral' as const,
        },
        {
          label: 'Acima da meta (+10%)',
          subtitle: 'Operador × máquina com meta cadastrada',
          sparkline: [],
          value: comMeta.length > 0 ? acima : '---',
          change:
            comMeta.length > 0
              ? `de ${comMeta.length} com meta`
              : 'Cadastre a meta de consumo da máquina',
          trend: acima > 0 ? ('down' as const) : ('neutral' as const),
        },
        {
          label: 'Combinações',
          subtitle: 'Operador × máquina medidos',
          sparkline: [],
          value: linhas.length > 0 ? linhas.length : '---',
          change: 'Ordenado do maior desvio',
          trend: 'neutral' as const,
        },
        {
          label: 'Método',
          subtitle: 'Como o consumo é calculado',
          sparkline: [],
          value: 'Tanque cheio',
          change: 'Litros ÷ horas (ou km ÷ litros) entre dois tanques cheios',
          trend: 'neutral' as const,
        },
      ],
      totalCount: linhas.length,
    };
  } catch (error) {
    console.warn('[EficienciaDiesel] Error:', error);
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};
