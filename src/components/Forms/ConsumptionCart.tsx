import React, { useState, useEffect, useRef } from 'react';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import { listaComCache, chaveListaCampo } from '../../lib/listaComCache';
import { SearchableSelect } from './SearchableSelect';
import { LeitorCodigoBarras } from './LeitorCodigoBarras';
import { acharPorCodigo } from '../../lib/leitorCodigo';
import { Plus, Trash2, Package, Layers, Activity, AlertTriangle } from 'lucide-react';
import toast from 'react-hot-toast';
import { SaldoDoItem, SeletorLoteSaida, CampoLoteEntrada } from './ConsumptionCartSaldo';
import { CampoLoteFrasco } from './CampoLoteFrasco';
import { ReservadoDoItem, SeletorReservaLinha } from './ReservaReceitaCampos';

export interface ConsumptionItem {
  id: string;
  produto_id: string;
  nome: string;
  quantidade: number;
  unidade: string;
  custo_medio: number;
  custo_padrao?: number; // referência do cadastro do insumo
  peso_unitario_kg?: number | null; // kg por unidade do estoque (saco, un...), quando informado
  deposito_id: string;

  // Specific for Health/Sanidade
  via_aplicacao?: string;
  local_aplicacao?: string;
  carencia_abate_dias?: number;
  carencia_leite_dias?: number;

  // Specific for Movement/Inventory
  valor_unitario?: number;
  lote?: string;
  data_validade?: string;

  // EST-29: reserva de estoque que esta saída consome (Sanidade).
  reserva_id?: string;

  // Sanidade coletiva: a `quantidade` é a dose de UM animal ('ANIMAL', padrão) ou a
  // dose por 100 kg de peso vivo ('PV100'). O servidor multiplica pelo nº de animais
  // (ou pelo peso de cada um) ao dar baixa no estoque.
  dose_modo?: 'ANIMAL' | 'PV100';
}

/** Alvo (animal único ou lote) usado para projetar o consumo TOTAL na tela. */
export interface ConsumptionTarget {
  count: number;
  totalWeightKg: number;
  /** animais do alvo sem peso atual registrado (dose por peso não os cobre bem) */
  semPeso?: number;
  label?: string;
}

/** Quantidade total (na unidade do produto) e custo total estimados para o alvo. */
export const calcConsumoTotal = (
  item: Pick<ConsumptionItem, 'quantidade' | 'custo_medio' | 'dose_modo'>,
  target?: ConsumptionTarget | null
): { totalQty: number; custoTotal: number } => {
  const q = Number(item.quantidade) || 0;
  const custo = Number(item.custo_medio) || 0;
  if (!target || target.count <= 0) {
    return { totalQty: q, custoTotal: q * custo };
  }
  const totalQty =
    item.dose_modo === 'PV100' ? (q * (Number(target.totalWeightKg) || 0)) / 100 : q * target.count;
  return { totalQty, custoTotal: totalQty * custo };
};

const fmtQtd = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 3 });
const fmtBRL = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

interface ConsumptionCartProps {
  items: ConsumptionItem[];
  onChange: (items: ConsumptionItem[]) => void;
  title?: string;
  subtitle?: string;

  // Feature flags for specific modules
  showHealthFields?: boolean;
  filterModule?: string;
  mode?: 'consumption' | 'formulation' | 'movement';
  isEntry?: boolean; // For movement mode: is it an IN operation?
  hideDeposit?: boolean;
  /**
   * Depósito escolhido no cabeçalho do formulário (origem da saída/transferência, destino da
   * entrada). As linhas partem dele; antes todas nasciam no primeiro depósito da lista e o
   * "depósito padrão" do cabeçalho nunca valia, e a transferência de 2+ itens saía do depósito errado.
   */
  depositoPadraoId?: string;
  /**
   * Quando informado (sanidade coletiva), a coluna vira "Dose por animal" e cada linha
   * mostra "× N animais = TOTAL", o custo total e o saldo do depósito antes/depois.
   */
  targetAnimals?: ConsumptionTarget | null;
  /** Permite o modo "dose por 100 kg PV" (só com targetAnimals). */
  allowWeightDose?: boolean;
  /** Exemplo de categoria citado no aviso de "nenhum produto disponível" (ex.: Combustíveis). */
  exemploCategoria?: string;
}

// Id temporário gerado fora do render para manter a pureza
const newItemId = () => Math.random().toString(36).substr(2, 9);

export const ConsumptionCart: React.FC<ConsumptionCartProps> = ({
  items,
  onChange,
  title = 'Insumos Consumidos',
  subtitle = 'Informe os produtos, quantidades e depósitos de saída.',
  showHealthFields = false,
  filterModule,
  mode = 'consumption',
  isEntry = false,
  hideDeposit = false,
  depositoPadraoId = '',
  targetAnimals = null,
  allowWeightDose = false,
  exemploCategoria = 'Medicamentos ou Vacinas',
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, activeFarmId } = useFarmFilter();
  const [products, setProducts] = useState<any[]>([]);
  const [deposits, setDeposits] = useState<any[]>([]);
  // Depósito de terceiros: a saída não tem custo para a fazenda (EST-29), então a estimativa também é zero.
  const comCustoDoDeposito = <T extends { deposito_id?: string; custo_medio?: number }>(i: T): T =>
    deposits.find((d) => d.id === i.deposito_id)?.de_terceiros ? { ...i, custo_medio: 0 } : i;
  const [loading, setLoading] = useState(false);
  // Saldo por "depósito|produto" (na unidade do produto) — só com alvo coletivo.
  const [saldos, setSaldos] = useState<Record<string, number>>({});
  const comAlvo = !!targetAnimals && targetAnimals.count > 0;

  // Consulta o saldo de cada depósito/produto escolhido (mesma fórmula do trigger de
  // estoque negativo). Falha silenciosa: sem saldo a linha só não mostra o "antes/depois".
  const chaveSaldo = items
    .filter((i) => i.produto_id && i.deposito_id)
    .map((i) => `${i.deposito_id}|${i.produto_id}`)
    .sort()
    .join(',');
  useEffect(() => {
    if (!comAlvo || !activeTenantId || !chaveSaldo) {
      return;
    }
    let cancelado = false;
    const porDeposito: Record<string, string[]> = {};
    chaveSaldo.split(',').forEach((k) => {
      const [dep, prod] = k.split('|');
      (porDeposito[dep] ||= []).push(prod);
    });
    (async () => {
      const novo: Record<string, number> = {};
      for (const [dep, prods] of Object.entries(porDeposito)) {
        // eslint-disable-next-line no-await-in-loop
        const { data, error } = await (supabase as any).rpc('get_saldo_insumos_deposito', {
          p_tenant_id: activeTenantId,
          p_deposito_id: dep,
          p_produto_ids: Array.from(new Set(prods)),
        });
        if (!error && Array.isArray(data)) {
          data.forEach((r: any) => {
            novo[`${dep}|${r.produto_id}`] = Number(r.saldo) || 0;
          });
        }
      }
      if (!cancelado) {
        setSaldos((prev) => ({ ...prev, ...novo }));
      }
    })();
    return () => {
      cancelado = true;
    };
  }, [comAlvo, activeTenantId, chaveSaldo]);

  // A lista de depósitos chega DEPOIS da linha inicial do carrinho: a linha ficava com o
  // depósito vazio ("Selec...") e a tela não mostrava de onde sairia a baixa. Assim que a
  // lista carrega, preenche as linhas sem depósito com o primeiro da lista.
  const depositoInicial = depositoPadraoId || (deposits.length > 0 ? deposits[0].id : '');
  useEffect(() => {
    if ((mode !== 'consumption' && mode !== 'movement') || !depositoInicial) {
      return;
    }
    if (hideDeposit) {
      // transferência: a coluna de depósito é oculta, todas as linhas saem da origem do cabeçalho
      if (depositoPadraoId && items.some((i) => i.deposito_id !== depositoPadraoId)) {
        onChange(items.map((i) => ({ ...i, deposito_id: depositoPadraoId })));
      }
      return;
    }
    if (items.some((i) => !i.deposito_id)) {
      onChange(items.map((i) => (i.deposito_id ? i : { ...i, deposito_id: depositoInicial })));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [depositoInicial, items, hideDeposit]);

  // Sem depósito padrão no cabeçalho, a linha nascia no 1º depósito da lista mesmo que o
  // produto não estivesse lá. Ao escolher o produto, troca para o depósito com MAIOR saldo
  // dele (só se o usuário ainda não escolheu o depósito daquela linha).
  const depositoManual = useRef<Set<string>>(new Set());
  const produtoResolvido = useRef<Record<string, string>>({});
  // Sempre os itens mais recentes: o preenchimento do custo muda `items` enquanto o saldo carrega.
  const itensAtuais = useRef(items);
  useEffect(() => {
    itensAtuais.current = items;
  }, [items]);
  useEffect(() => {
    const saida = mode === 'consumption' || (mode === 'movement' && !isEntry);
    if (!saida || hideDeposit || depositoPadraoId || deposits.length < 2 || !activeTenantId) {
      return;
    }
    const pendentes = items.filter(
      (i) =>
        i.produto_id &&
        i.deposito_id === depositoInicial &&
        !depositoManual.current.has(i.id) &&
        produtoResolvido.current[i.id] !== i.produto_id
    );
    if (pendentes.length === 0) {
      return;
    }
    pendentes.forEach((i) => {
      produtoResolvido.current[i.id] = i.produto_id;
    });
    (async () => {
      const ids = Array.from(new Set(pendentes.map((i) => i.produto_id)));
      const melhor: Record<string, { dep: string; saldo: number }> = {};
      for (const d of deposits) {
        // eslint-disable-next-line no-await-in-loop
        const { data, error } = await (supabase as any).rpc('get_saldo_insumos_deposito', {
          p_tenant_id: activeTenantId,
          p_deposito_id: d.id,
          p_produto_ids: ids,
        });
        if (error || !Array.isArray(data)) {
          continue;
        }
        data.forEach((r: any) => {
          const s = Number(r.saldo) || 0;
          if (s > 0 && (!melhor[r.produto_id] || s > melhor[r.produto_id].saldo)) {
            melhor[r.produto_id] = { dep: d.id, saldo: s };
          }
        });
      }
      onChange(
        itensAtuais.current.map((i) => {
          const alvo = melhor[i.produto_id];
          const era = pendentes.some((p) => p.id === i.id);
          return era &&
            alvo &&
            i.deposito_id === depositoInicial &&
            !depositoManual.current.has(i.id)
            ? { ...i, deposito_id: alvo.dep }
            : i;
        })
      );
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [items, deposits, mode, isEntry, hideDeposit, depositoPadraoId, activeTenantId]);

  // Trocar o depósito padrão no cabeçalho leva as linhas junto (cada linha ainda pode mudar).
  const [padraoAnterior, setPadraoAnterior] = useState(depositoPadraoId);
  if (padraoAnterior !== depositoPadraoId) {
    setPadraoAnterior(depositoPadraoId);
    if (depositoPadraoId && items.length > 0 && (mode === 'consumption' || mode === 'movement')) {
      onChange(items.map((i) => ({ ...i, deposito_id: depositoPadraoId })));
    }
  }

  const fetchData = async () => {
    setLoading(true);
    try {
      // 1. Fetch Deposits
      const depRes = await applyFarmFilter(
        supabase
          .from('depositos')
          .select('id, nome, de_terceiros, proprietario_nome')
          .eq('tenant_id', activeTenantId)
      )
        .eq('status', 'ativo')
        .is('deleted_at', null)
        .order('nome');
      const { data: depData } = await listaComCache<any>(
        chaveListaCampo('carrinho_depositos', activeTenantId, activeFarmId),
        depRes
      );
      if (depData) {
        setDeposits(depData);
      }

      // 2. Fetch Products
      let pQuery = supabase
        .from('produtos')
        .select(
          `
          id, nome, unidade, ean, codigo, peso_unitario_kg, custo_medio, custo_padrao, custo_ultima_compra, is_storable, controla_lote, categoria_id, carencia_abate_dias, carencia_leite_dias,
          categorias_sistema!produtos_categoria_id_fkey(nome)
        `
        )
        .eq('tenant_id', activeTenantId)
        .eq('is_active', true)
        .is('deleted_at', null);

      if (filterModule) {
        const allowedModules = ['geral', filterModule];
        if (filterModule.startsWith('bovinocultura_')) {
          allowedModules.push('bovinocultura_geral');
          // Legado: categorias criadas quando o módulo ainda se chamava "pecuaria"
          // (ex.: Medicamentos/Vacinas ligadas a `pecuaria_sanidade`) sumiam do
          // carrinho — não dava para selecionar nenhum fármaco na Sanidade.
          allowedModules.push(
            filterModule.replace('bovinocultura_', 'pecuaria_'),
            'pecuaria_geral'
          );
        }
        if (filterModule.startsWith('frota_')) {
          allowedModules.push('frota_geral');
        }

        const { data: catData } = await supabase
          .from('categorias_sistema')
          .select('id')
          .eq('tenant_id', activeTenantId)
          .eq('modulo', 'estoque')
          // Categoria sem módulo vinculado (criada pelo cadastro do insumo) vale como "geral":
          // `.in()` sozinho descartava NULL e o produto sumia do carrinho de Sanidade/Nutrição/Frota.
          .or(`modulo_vinculado.is.null,modulo_vinculado.in.(${allowedModules.join(',')})`);

        if (catData && catData.length > 0) {
          pQuery = pQuery.in(
            'categoria_id',
            catData.map((c: any) => c.id)
          );
        }
      }

      // EST-28: movimentação de estoque só lista item estocável (serviço não tem saldo).
      if (mode === 'movement') {
        pQuery = pQuery.neq('is_storable', false).or('tipo.is.null,tipo.eq.produto');
      }

      const prodRes = await pQuery.order('nome');
      const { data: prodData } = await listaComCache<any>(
        chaveListaCampo('carrinho_produtos', activeTenantId, filterModule, mode),
        prodRes
      );
      if (prodData) {
        setProducts(prodData);
      }
    } catch (err) {
      console.error('Error fetching data for StockConsumptionCart', err);
    } finally {
      setLoading(false);
    }
  };

  const handleAddItem = () => {
    const newItem: ConsumptionItem = {
      id: newItemId(),
      produto_id: '',
      nome: '',
      quantidade: 0,
      unidade: 'UN',
      custo_medio: 0,
      deposito_id: depositoInicial,
      via_aplicacao: showHealthFields ? 'IM' : undefined,
      local_aplicacao: showHealthFields ? '' : undefined,
      carencia_abate_dias: showHealthFields ? 0 : undefined,
      carencia_leite_dias: showHealthFields ? 0 : undefined,
      valor_unitario: mode === 'movement' && isEntry ? 0 : undefined,
      lote: mode === 'movement' ? '' : undefined,
      data_validade: mode === 'movement' ? '' : undefined,
    };
    onChange([...items, newItem]);
  };

  useEffect(() => {
    if (activeTenantId) {
      queueMicrotask(() => {
        fetchData();
      });
    }
  }, [activeTenantId]);

  useEffect(() => {
    if (items.length === 0) {
      handleAddItem();
    }
  }, [items.length]);

  const handleRemoveItem = (id: string) => {
    onChange(items.filter((item) => item.id !== id));
  };

  const handleUpdateItem = (id: string, updates: Partial<ConsumptionItem>) => {
    onChange(items.map((item) => (item.id === id ? { ...item, ...updates } : item)));
  };

  // Leitor de código: soma 1 se o produto já está na lista; senão preenche a linha em branco.
  const aoLerCodigo = (codigo: string) => {
    const produto = acharPorCodigo(products, codigo);
    if (!produto) {
      toast.error(`Código ${codigo} não está cadastrado.`);
      return;
    }
    const existente = items.find((i) => i.produto_id === produto.id);
    if (existente) {
      handleUpdateItem(existente.id, { quantidade: Number(existente.quantidade || 0) + 1 });
      toast.success(`${produto.nome}: +1`);
      return;
    }
    const vazio = [...items].reverse().find((i) => !i.produto_id);
    if (!vazio) {
      toast.error('Não há linha em branco: use Adicionar Item e leia de novo.');
      return;
    }
    handleSelectProduct(vazio.id, produto.id, 1);
    toast.success(`${produto.nome} adicionado`);
  };

  const handleSelectProduct = (itemId: string, productId: string, quantidadeInicial?: number) => {
    const product = products.find((p) => p.id === productId);
    if (!product) {
      return;
    }

    // Hierarquia de custo:
    // 1. is_storable=true  → custo_medio (calculado pelas NFs)
    // 2. is_storable=false → custo_ultima_compra (último preço da NF)
    // 3. Fallback          → custo_padrao (informado manualmente no cadastro)
    let custoRef: number;
    if (product.is_storable) {
      custoRef = product.custo_medio || product.custo_padrao || 0;
    } else {
      custoRef = product.custo_ultima_compra || product.custo_padrao || 0;
    }

    const updatedItem = {
      produto_id: product.id,
      nome: product.nome,
      unidade: product.unidade || 'UN',
      custo_medio: custoRef,
      custo_padrao: product.custo_padrao || 0,
      peso_unitario_kg: product.peso_unitario_kg ?? null,
      ...(quantidadeInicial !== undefined && { quantidade: quantidadeInicial }),
      // Entrada manual: o valor unitário já vem preenchido (custo médio, última compra ou custo
      // padrão) para a entrada não nascer a custo zero e baixar o custo médio do produto.
      ...(mode === 'movement' &&
        isEntry && {
          valor_unitario:
            product.custo_medio || product.custo_ultima_compra || product.custo_padrao || 0,
        }),
      ...(showHealthFields && {
        carencia_abate_dias: product.carencia_abate_dias || 0,
        carencia_leite_dias: product.carencia_leite_dias || 0,
      }),
    };

    // Trocar o produto da linha descarta o lote, a validade e a reserva do produto anterior: o lote
    // antigo continuava no estado (e a baixa falhava com "lote não existe no estoque").
    const newItems = items.map((item) =>
      item.id === itemId
        ? {
            ...item,
            ...updatedItem,
            ...(item.produto_id && item.produto_id !== product.id
              ? {
                  lote: mode === 'movement' ? '' : undefined,
                  data_validade: undefined,
                  reserva_id: undefined,
                }
              : {}),
          }
        : item
    );

    if (items[items.length - 1].id === itemId) {
      const newItem: ConsumptionItem = {
        id: newItemId(),
        produto_id: '',
        nome: '',
        quantidade: 0,
        unidade: 'UN',
        custo_medio: 0,
        deposito_id: depositoInicial,
        via_aplicacao: showHealthFields ? 'IM' : undefined,
        local_aplicacao: showHealthFields ? '' : undefined,
        carencia_abate_dias: showHealthFields ? 0 : undefined,
        carencia_leite_dias: showHealthFields ? 0 : undefined,
        valor_unitario: mode === 'movement' && isEntry ? 0 : undefined,
        lote: mode === 'movement' ? '' : undefined,
        data_validade: mode === 'movement' ? '' : undefined,
      };
      newItems.push(newItem);
    }

    onChange(newItems);
  };

  // Nº de colunas da tabela (linha de resumo ocupa a largura toda).
  const colCount =
    1 +
    (!hideDeposit && (mode === 'consumption' || mode === 'movement') ? 1 : 0) +
    1 +
    (showHealthFields ? 2 : 0) +
    (mode === 'movement' ? (isEntry ? 3 : 2) : 0) +
    (mode !== 'movement' ? 1 : 0) +
    1;

  return (
    <div
      style={{
        background: 'hsl(var(--bg-card))',
        border: '1px solid hsl(var(--border))',
        borderRadius: '16px',
        overflow: 'hidden',
        marginTop: '16px',
      }}
    >
      <div
        style={{
          padding: '16px 20px',
          borderBottom: '1px solid hsl(var(--border))',
          display: 'flex',
          justifyContent: 'space-between',
          alignItems: 'center',
          background: 'hsl(var(--bg-main) / 0.3)',
        }}
      >
        <div>
          <h4
            style={{
              margin: 0,
              fontSize: '13px',
              fontWeight: 800,
              color: 'hsl(var(--text-main))',
              display: 'flex',
              alignItems: 'center',
              gap: '8px',
            }}
          >
            <Layers size={16} /> {title}
          </h4>
          <p style={{ margin: '4px 0 0 0', fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
            {subtitle}
          </p>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
          <LeitorCodigoBarras onCodigo={aoLerCodigo} />
          <button
            type="button"
            onClick={handleAddItem}
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '6px',
              background: 'hsl(var(--brand))',
              color: '#fff',
              border: 'none',
              padding: '8px 14px',
              borderRadius: '10px',
              fontSize: '11px',
              fontWeight: 800,
              cursor: 'pointer',
            }}
          >
            <Plus size={14} /> Adicionar Item
          </button>
        </div>
      </div>

      {!loading && products.length === 0 && (
        <div
          role="status"
          style={{
            margin: '0 0 12px',
            padding: '10px 12px',
            borderRadius: '10px',
            background: 'rgba(245, 158, 11, 0.1)',
            color: '#92400e',
            fontSize: '12px',
            fontWeight: 600,
            display: 'flex',
            gap: '8px',
            alignItems: 'flex-start',
          }}
        >
          <AlertTriangle size={14} style={{ flexShrink: 0, marginTop: '2px' }} />
          <span>
            Nenhum produto disponível para este módulo. Cadastre o produto em Estoque, ativo e com
            uma categoria de estoque{filterModule ? ' ligada a este módulo' : ''} (ex.:{' '}
            {exemploCategoria}); produto sem categoria não aparece aqui.
          </span>
        </div>
      )}

      <div style={{ overflowX: 'auto' }}>
        <table
          style={{
            width: '100%',
            borderCollapse: 'collapse',
            tableLayout: 'fixed',
            minWidth: mode === 'formulation' ? '100%' : '0',
          }}
        >
          <thead>
            <tr>
              <th
                style={{
                  textAlign: 'left',
                  padding: '12px 8px',
                  fontSize: '10px',
                  fontWeight: 800,
                  color: 'hsl(var(--text-muted))',
                  textTransform: 'uppercase',
                  borderBottom: '1px solid hsl(var(--border))',
                  width: '200px',
                }}
              >
                Insumo / Produto
              </th>
              {!hideDeposit && (mode === 'consumption' || mode === 'movement') && (
                <th
                  style={{
                    textAlign: 'left',
                    padding: '12px 8px',
                    fontSize: '10px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    borderBottom: '1px solid hsl(var(--border))',
                    width: '115px',
                  }}
                >
                  {mode === 'movement' && isEntry
                    ? 'Depósito de Destino'
                    : mode === 'movement'
                      ? 'Depósito'
                      : 'Depósito de Saída'}
                </th>
              )}
              <th
                style={{
                  textAlign: 'left',
                  padding: '12px 8px',
                  fontSize: '10px',
                  fontWeight: 800,
                  color: 'hsl(var(--text-muted))',
                  textTransform: 'uppercase',
                  borderBottom: '1px solid hsl(var(--border))',
                  width: mode === 'formulation' ? '70px' : comAlvo ? '110px' : '80px',
                }}
                title={
                  comAlvo
                    ? 'Quantidade aplicada em CADA animal (o total é calculado abaixo)'
                    : undefined
                }
              >
                {comAlvo ? 'Dose por animal' : 'Qtd'}
              </th>

              {showHealthFields && (
                <>
                  <th
                    style={{
                      textAlign: 'left',
                      padding: '12px 8px',
                      fontSize: '10px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      borderBottom: '1px solid hsl(var(--border))',
                      width: '75px',
                    }}
                  >
                    Via
                  </th>
                  <th
                    style={{
                      textAlign: 'left',
                      padding: '12px 8px',
                      fontSize: '10px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      borderBottom: '1px solid hsl(var(--border))',
                      width: '90px',
                    }}
                  >
                    Lote (Fab.)
                  </th>
                </>
              )}

              {mode === 'movement' && (
                <>
                  {isEntry && (
                    <th
                      style={{
                        textAlign: 'left',
                        padding: '12px 8px',
                        fontSize: '10px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted))',
                        textTransform: 'uppercase',
                        borderBottom: '1px solid hsl(var(--border))',
                        width: '100px',
                      }}
                    >
                      V. Unitário
                    </th>
                  )}
                  <th
                    style={{
                      textAlign: 'left',
                      padding: '12px 8px',
                      fontSize: '10px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      borderBottom: '1px solid hsl(var(--border))',
                      width: '120px',
                    }}
                  >
                    Lote
                  </th>
                  <th
                    style={{
                      textAlign: 'left',
                      padding: '12px 8px',
                      fontSize: '10px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      borderBottom: '1px solid hsl(var(--border))',
                      width: '120px',
                    }}
                  >
                    Validade
                  </th>
                </>
              )}

              {mode !== 'movement' && (
                <th
                  style={{
                    textAlign: 'left',
                    padding: '12px 8px',
                    fontSize: '10px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    borderBottom: '1px solid hsl(var(--border))',
                    width: '90px',
                  }}
                >
                  Custo (Est)
                </th>
              )}
              <th style={{ borderBottom: '1px solid hsl(var(--border))', width: '45px' }} />
            </tr>
          </thead>
          <tbody>
            {items.map((item) => (
              <React.Fragment key={item.id}>
                <tr>
                  <td
                    style={{
                      padding: '8px 8px',
                      borderBottom: '1px solid hsl(var(--border) / 0.5)',
                    }}
                  >
                    <SearchableSelect
                      value={item.produto_id}
                      onChange={(val: any) => handleSelectProduct(item.id, val)}
                      options={products.map((p) => ({
                        value: p.id,
                        label: `${p.nome} (${p.unidade || 'UN'})`,
                      }))}
                      placeholder="Selecione o produto..."
                      height="36px"
                    />
                  </td>
                  {!hideDeposit && (mode === 'consumption' || mode === 'movement') && (
                    <td
                      style={{
                        padding: '8px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <SearchableSelect
                        value={item.deposito_id}
                        onChange={(val: any) => {
                          depositoManual.current.add(item.id);
                          handleUpdateItem(item.id, { deposito_id: val });
                        }}
                        options={deposits.map((d) => ({ value: d.id, label: d.nome }))}
                        placeholder="Selecione..."
                        height="36px"
                      />
                    </td>
                  )}
                  <td
                    style={{
                      padding: '8px 8px',
                      borderBottom: '1px solid hsl(var(--border) / 0.5)',
                    }}
                  >
                    <div style={{ position: 'relative', display: 'flex', alignItems: 'center' }}>
                      <input
                        type="number"
                        step="0.01"
                        className="tauze-input"
                        style={{
                          padding: comAlvo ? '0 54px 0 8px' : '0 8px',
                          height: '36px',
                          textAlign: 'left',
                          width: '100%',
                        }}
                        value={item.quantidade || ''}
                        onChange={(e) =>
                          handleUpdateItem(item.id, { quantidade: parseFloat(e.target.value) || 0 })
                        }
                        placeholder="0"
                      />
                      <span
                        style={{
                          position: 'absolute',
                          right: '8px',
                          fontSize: '10px',
                          color: 'hsl(var(--text-muted))',
                          pointerEvents: 'none',
                        }}
                      >
                        {comAlvo && item.dose_modo === 'PV100'
                          ? `${item.unidade}/100kg`
                          : item.unidade}
                      </span>
                    </div>
                    {!isEntry && mode === 'movement' && item.produto_id && (
                      <div
                        style={{
                          fontSize: '10px',
                          color: 'hsl(var(--text-muted))',
                          marginTop: '4px',
                        }}
                      >
                        <SaldoDoItem
                          produtoId={item.produto_id}
                          depositoId={item.deposito_id}
                          unidade={item.unidade}
                          quantidade={Number(item.quantidade) || 0}
                        />
                      </div>
                    )}
                    {showHealthFields && item.produto_id && item.deposito_id && (
                      <div
                        style={{
                          fontSize: '10px',
                          color: 'hsl(var(--text-muted))',
                          marginTop: '4px',
                        }}
                      >
                        <ReservadoDoItem
                          produtoId={item.produto_id}
                          depositoId={item.deposito_id}
                          unidade={item.unidade}
                        />
                        {(() => {
                          const dep = deposits.find((d) => d.id === item.deposito_id);
                          return dep?.de_terceiros ? (
                            <div style={{ color: '#b45309', fontWeight: 700 }}>
                              Depósito de terceiros
                              {dep.proprietario_nome ? ` (${dep.proprietario_nome})` : ''}: a saída
                              é permitida, mas o custo do manejo no animal é zero.
                            </div>
                          ) : null;
                        })()}
                        <SeletorReservaLinha
                          produtoId={item.produto_id}
                          depositoId={item.deposito_id}
                          unidade={item.unidade}
                          value={item.reserva_id || ''}
                          onChange={(reserva_id) => handleUpdateItem(item.id, { reserva_id })}
                        />
                      </div>
                    )}
                  </td>

                  {showHealthFields && (
                    <>
                      <td
                        style={{
                          padding: '8px 8px',
                          borderBottom: '1px solid hsl(var(--border) / 0.5)',
                        }}
                      >
                        <select
                          className="tauze-input"
                          style={{ height: '36px', fontSize: '12px' }}
                          value={item.via_aplicacao || ''}
                          onChange={(e) =>
                            handleUpdateItem(item.id, { via_aplicacao: e.target.value })
                          }
                        >
                          <option value="IM">IM</option>
                          <option value="SC">SC</option>
                          <option value="IV">IV</option>
                          <option value="ORAL">Oral</option>
                          <option value="TOPICO">Tópico</option>
                        </select>
                      </td>
                      <td
                        style={{
                          padding: '8px 8px',
                          borderBottom: '1px solid hsl(var(--border) / 0.5)',
                        }}
                      >
                        <CampoLoteFrasco
                          produtoId={item.produto_id}
                          depositoId={item.deposito_id}
                          value={item.lote || ''}
                          onChange={(lote, validade) =>
                            handleUpdateItem(item.id, { lote, data_validade: validade })
                          }
                        />
                      </td>
                    </>
                  )}

                  {mode === 'movement' && (
                    <>
                      {isEntry && (
                        <td
                          style={{
                            padding: '8px 8px',
                            borderBottom: '1px solid hsl(var(--border) / 0.5)',
                          }}
                        >
                          <div
                            style={{ position: 'relative', display: 'flex', alignItems: 'center' }}
                          >
                            <span
                              style={{
                                position: 'absolute',
                                left: '8px',
                                fontSize: '10px',
                                color: 'hsl(var(--text-muted))',
                                pointerEvents: 'none',
                              }}
                            >
                              R$
                            </span>
                            <input
                              type="number"
                              step="0.01"
                              className="tauze-input"
                              style={{
                                padding: '0 8px 0 24px',
                                height: '36px',
                                textAlign: 'left',
                                width: '100%',
                              }}
                              value={item.valor_unitario || ''}
                              onChange={(e) =>
                                handleUpdateItem(item.id, {
                                  valor_unitario: parseFloat(e.target.value) || 0,
                                })
                              }
                              placeholder="0.00"
                            />
                          </div>
                        </td>
                      )}
                      <td
                        style={{
                          padding: '8px 8px',
                          borderBottom: '1px solid hsl(var(--border) / 0.5)',
                        }}
                      >
                        {isEntry ? (
                          <CampoLoteEntrada
                            produtoId={item.produto_id}
                            depositoId={item.deposito_id}
                            value={item.lote || ''}
                            onChange={(lote) => handleUpdateItem(item.id, { lote })}
                            listaId={`lotes-${item.id}`}
                            obrigatorio={
                              !!products.find((p) => p.id === item.produto_id)?.controla_lote
                            }
                          />
                        ) : (
                          <SeletorLoteSaida
                            produtoId={item.produto_id}
                            depositoId={item.deposito_id}
                            value={item.lote || ''}
                            quantidade={Number(item.quantidade) || 0}
                            onChange={(lote, validade) =>
                              handleUpdateItem(item.id, { lote, data_validade: validade })
                            }
                          />
                        )}
                      </td>
                      <td
                        style={{
                          padding: '8px 8px',
                          borderBottom: '1px solid hsl(var(--border) / 0.5)',
                        }}
                      >
                        <input
                          type="date"
                          className="tauze-input"
                          style={{ height: '36px' }}
                          disabled={!isEntry}
                          title={!isEntry ? 'A validade vem do lote escolhido.' : undefined}
                          value={item.data_validade || ''}
                          onChange={(e) =>
                            handleUpdateItem(item.id, { data_validade: e.target.value })
                          }
                        />
                      </td>
                    </>
                  )}

                  {mode !== 'movement' && (
                    <td
                      style={{
                        padding: '8px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                        <div
                          style={{
                            position: 'relative',
                            display: 'flex',
                            alignItems: 'center',
                            flex: 1,
                          }}
                        >
                          <span
                            style={{
                              position: 'absolute',
                              left: '8px',
                              fontSize: '10px',
                              color: 'hsl(var(--text-muted))',
                              pointerEvents: 'none',
                            }}
                          >
                            R$
                          </span>
                          <input
                            type="number"
                            step="0.01"
                            className="tauze-input"
                            style={{
                              padding: '0 8px 0 26px',
                              height: '36px',
                              textAlign: 'left',
                              width: '100%',
                              fontSize: '12px',
                              fontWeight: 700,
                            }}
                            value={item.custo_medio || ''}
                            onChange={(e) =>
                              handleUpdateItem(item.id, {
                                custo_medio: parseFloat(e.target.value) || 0,
                              })
                            }
                            placeholder="0.00"
                          />
                        </div>
                        {item.custo_padrao &&
                          item.custo_padrao > 0 &&
                          Math.abs((item.custo_medio || 0) - item.custo_padrao) > 0.01 && (
                            <span
                              title={`Custo padrão cadastrado: R$ ${item.custo_padrao.toFixed(2)}`}
                              style={{ color: '#f59e0b', cursor: 'help', flexShrink: 0 }}
                            >
                              <AlertTriangle size={14} />
                            </span>
                          )}
                      </div>
                    </td>
                  )}
                  <td
                    style={{
                      padding: '8px 8px',
                      borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      textAlign: 'center',
                    }}
                  >
                    <button
                      type="button"
                      onClick={() => handleRemoveItem(item.id)}
                      style={{
                        background: 'none',
                        border: 'none',
                        color: '#ef4444',
                        cursor: 'pointer',
                        padding: '4px',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                      }}
                      title="Remover"
                    >
                      <Trash2 size={16} />
                    </button>
                  </td>
                </tr>
                {comAlvo &&
                  targetAnimals &&
                  item.produto_id &&
                  (() => {
                    const { totalQty, custoTotal } = calcConsumoTotal(
                      comCustoDoDeposito(item),
                      targetAnimals
                    );
                    const saldo = saldos[`${item.deposito_id}|${item.produto_id}`];
                    const temSaldo = typeof saldo === 'number';
                    // Mesmo produto+depósito em outras linhas também sai do mesmo saldo.
                    const outrasLinhas = items
                      .filter(
                        (o) =>
                          o.id !== item.id &&
                          o.produto_id === item.produto_id &&
                          o.deposito_id === item.deposito_id
                      )
                      .reduce((a, o) => a + calcConsumoTotal(o, targetAnimals).totalQty, 0);
                    const saidaTotal = totalQty + outrasLinhas;
                    const excede = temSaldo && saidaTotal > (saldo as number) + 1e-9;
                    const modoPV = item.dose_modo === 'PV100';
                    const nAnimais = targetAnimals.count;
                    return (
                      <tr>
                        <td
                          colSpan={colCount}
                          style={{
                            padding: '0 8px 10px',
                            borderBottom: '1px solid hsl(var(--border) / 0.5)',
                          }}
                        >
                          <div
                            style={{
                              display: 'flex',
                              flexWrap: 'wrap',
                              alignItems: 'center',
                              gap: '8px 14px',
                              fontSize: '11px',
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            {allowWeightDose && (
                              <div style={{ display: 'inline-flex', gap: '4px' }}>
                                {(['ANIMAL', 'PV100'] as const).map((m) => {
                                  const ativo = (item.dose_modo || 'ANIMAL') === m;
                                  return (
                                    <button
                                      key={m}
                                      type="button"
                                      onClick={() => handleUpdateItem(item.id, { dose_modo: m })}
                                      style={{
                                        border: '1px solid hsl(var(--border))',
                                        background: ativo ? 'hsl(var(--brand))' : 'transparent',
                                        color: ativo ? '#fff' : 'hsl(var(--text-muted))',
                                        borderRadius: '8px',
                                        padding: '3px 9px',
                                        fontSize: '10px',
                                        fontWeight: 800,
                                        cursor: 'pointer',
                                      }}
                                    >
                                      {m === 'ANIMAL' ? 'Dose por animal' : 'Dose por 100 kg PV'}
                                    </button>
                                  );
                                })}
                              </div>
                            )}
                            <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
                              {modoPV
                                ? `${fmtQtd(Number(item.quantidade) || 0)} ${item.unidade}/100 kg × ${fmtQtd(targetAnimals.totalWeightKg)} kg (${nAnimais} ${nAnimais === 1 ? 'animal' : 'animais'}) = ${fmtQtd(totalQty)} ${item.unidade}`
                                : `${fmtQtd(Number(item.quantidade) || 0)} ${item.unidade} × ${nAnimais} ${nAnimais === 1 ? 'animal' : 'animais'} = ${fmtQtd(totalQty)} ${item.unidade}`}
                            </span>
                            <span>
                              Custo total:{' '}
                              <strong style={{ color: 'hsl(var(--brand))' }}>
                                {fmtBRL(custoTotal)}
                              </strong>
                            </span>
                            {temSaldo && (
                              <span
                                style={{
                                  color: excede ? '#dc2626' : undefined,
                                  fontWeight: excede ? 800 : 600,
                                }}
                              >
                                Saldo do depósito: {fmtQtd(saldo as number)} {item.unidade} →{' '}
                                {fmtQtd((saldo as number) - saidaTotal)} {item.unidade}
                              </span>
                            )}
                            {excede && (
                              <span
                                role="alert"
                                style={{
                                  display: 'inline-flex',
                                  alignItems: 'center',
                                  gap: '4px',
                                  color: '#dc2626',
                                  fontWeight: 800,
                                }}
                              >
                                <AlertTriangle size={12} /> O total excede o saldo do depósito.
                              </span>
                            )}
                            {modoPV && (targetAnimals.semPeso || 0) > 0 && (
                              <span style={{ color: '#b45309', fontWeight: 700 }}>
                                {targetAnimals.semPeso} animal(is) sem peso registrado: o servidor
                                recusa dose por peso nesses casos.
                              </span>
                            )}
                          </div>
                        </td>
                      </tr>
                    );
                  })()}
              </React.Fragment>
            ))}
          </tbody>
        </table>

        {items.length === 0 && (
          <div style={{ padding: '32px', textAlign: 'center', color: 'hsl(var(--text-muted))' }}>
            <Package size={24} style={{ margin: '0 auto 8px auto', opacity: 0.5 }} />
            <div style={{ fontSize: '12px', fontWeight: 600 }}>
              Nenhum insumo selecionado para esta movimentação.
            </div>
            <div style={{ fontSize: '11px', marginTop: '4px' }}>
              Clique em "Adicionar Item" acima para listar os produtos.
            </div>
          </div>
        )}
      </div>

      {items.length > 0 && (
        <div
          style={{
            padding: '12px 20px',
            background: 'hsl(var(--bg-main)/0.3)',
            borderTop: '1px solid hsl(var(--border))',
            display: 'flex',
            flexDirection: 'column',
            gap: '10px',
          }}
        >
          {/* ── Barra de proporção — apenas modo formulation ── */}
          {mode === 'formulation' &&
            (() => {
              const totalPct = items.reduce((acc, curr) => acc + (Number(curr.quantidade) || 0), 0);
              const isOk = totalPct >= 95 && totalPct <= 105;
              const isOver = totalPct > 105;
              const barColor = isOk ? '#10b981' : isOver ? '#ef4444' : '#f59e0b';
              const barWidth = Math.min(totalPct, 110);

              return (
                <div>
                  {/* Label + valor */}
                  <div
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      marginBottom: '5px',
                    }}
                  >
                    <span
                      style={{
                        fontSize: '11px',
                        fontWeight: 700,
                        color: 'hsl(var(--text-muted))',
                        textTransform: 'uppercase',
                        letterSpacing: '0.05em',
                      }}
                    >
                      Proporção Total da Formulação
                    </span>
                    <span style={{ fontSize: '14px', fontWeight: 900, color: barColor }}>
                      {totalPct.toFixed(1)}%
                    </span>
                  </div>

                  {/* Barra de progresso */}
                  <div
                    style={{
                      height: '6px',
                      borderRadius: '4px',
                      background: 'hsl(var(--border))',
                      overflow: 'hidden',
                      marginBottom: '6px',
                    }}
                  >
                    <div
                      style={{
                        height: '100%',
                        width: `${barWidth}%`,
                        background: barColor,
                        borderRadius: '4px',
                        transition: 'width 0.3s ease, background 0.3s ease',
                      }}
                    />
                  </div>

                  {/* Aviso se fora da faixa */}
                  {!isOk && (
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '6px',
                        padding: '6px 10px',
                        borderRadius: '7px',
                        background: isOver ? '#fef2f2' : '#fffbeb',
                        border: `1px solid ${isOver ? '#fecaca' : '#fde68a'}`,
                        color: isOver ? '#b91c1c' : '#92400e',
                        fontSize: '11px',
                        fontWeight: 600,
                      }}
                    >
                      <AlertTriangle size={13} />
                      {isOver
                        ? `Formulação acima de 100% (${totalPct.toFixed(1)}%) — revise as proporções.`
                        : `Formulação incompleta (${totalPct.toFixed(1)}%) — adicione mais ingredientes para atingir 100%.`}
                    </div>
                  )}
                </div>
              );
            })()}

          {/* ── Custo Total ── */}
          <div
            style={{
              display: 'flex',
              justifyContent: 'flex-end',
              alignItems: 'center',
              gap: '16px',
            }}
          >
            <div
              style={{
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
              }}
            >
              {comAlvo && targetAnimals
                ? `Custo Total Estimado (${targetAnimals.count} ${targetAnimals.count === 1 ? 'animal' : 'animais'})`
                : 'Custo Total Estimado'}
            </div>
            <div style={{ fontSize: '16px', fontWeight: 900, color: 'hsl(var(--brand))' }}>
              {fmtBRL(
                items.reduce(
                  (acc, curr) =>
                    acc +
                    calcConsumoTotal(comCustoDoDeposito(curr), comAlvo ? targetAnimals : null)
                      .custoTotal,
                  0
                )
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
