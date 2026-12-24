import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useMemo } from 'react';
import { SidePanel } from '../Layout/SidePanel';
import {
  ClipboardCheck,
  Search,
  Plus,
  AlertTriangle,
  CheckSquare,
  Square,
  Printer,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useQueryClient, useMutation, useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { formatDateBR, hojeBrasilia } from '../../utils/date';
import { useConfirm } from '../../contexts/ConfirmContext';
import { SearchableSelect } from '../Forms/SearchableSelect';
import { LeitorCodigoBarras } from '../Forms/LeitorCodigoBarras';
import { codigosIguais } from '../../lib/leitorCodigo';
import { categoriaEntraNoInventario, validarContagem } from '../../utils/inventarioCategorias';
import { folhaContagemHtml, qtdPorEmbalagem } from '../../lib/estoqueConsultas';
import { lerTudo } from '../../utils/supabasePaging';
import { CampoNumero } from '../Form/CampoNumero';

interface AuditExecutionModalProps {
  isOpen: boolean;
  onClose: () => void;
  audit: any | null;
}

export const AuditExecutionModal: React.FC<AuditExecutionModalProps> = ({
  isOpen,
  onClose,
  audit,
}) => {
  const { activeTenantId } = useTenant();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [loading, setLoading] = useState(false);

  // State to hold user input
  // key: "produto_id|lote"
  const [counts, setCounts] = useState<
    Record<string, { quantidade: string; confirmado_zero: boolean; is_extra: boolean }>
  >({});

  // State for extra items added by the user
  const [extraItems, setExtraItems] = useState<any[]>([]);
  const [buscandoExtra, setBuscandoExtra] = useState(false);
  // Contagem por embalagem (EST-15): quantidade de caixas/frascos × fator vira a quantidade na unidade.
  const [emb, setEmb] = useState<Record<string, { id: string; qtd: string }>>({});

  // Revisão das divergências: motivo obrigatório por item antes de enviar (EST-10).
  const [revisando, setRevisando] = useState(false);
  const [motivos, setMotivos] = useState<Record<string, { motivo: string; detalhe: string }>>({});

  // Nome do depósito para o cabeçalho (antes aparecia o identificador interno).
  const { data: depositoNome } = useQuery({
    queryKey: ['audit_deposito_nome', audit?.deposito_id, activeTenantId],
    queryFn: async () => {
      const { data } = await supabase
        .from('depositos')
        .select('nome')
        .eq('id', audit.deposito_id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      return data?.nome || null;
    },
    enabled: isOpen && !!audit?.deposito_id && !!activeTenantId,
  });

  // Produtos que podem entrar como "item extra": achados na prateleira sem saldo no sistema.
  // Sem isto, um depósito com saldo zero (ou um produto zerado) não tinha como ser contado.
  const { data: produtosDoEscopo = [] } = useQuery({
    queryKey: ['audit_produtos_extra', audit?.id, activeTenantId],
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .from('produtos')
          .select(
            'id, nome, unidade, ean, codigo, categorias_sistema!produtos_categoria_id_fkey (nome)'
          )
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .eq('is_storable', true)
          .neq('tipo', 'servico')
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return (data || []).filter((p: any) =>
        categoriaEntraNoInventario(audit?.categoria, p.categorias_sistema?.nome)
      );
    },
    enabled: isOpen && !!audit && !!activeTenantId && buscandoExtra,
  });

  // Fetch Expected Items
  const { data: expectedItems = [], isLoading: isLoadingExpected } = useQuery({
    queryKey: ['audit_expected_items', audit?.id, activeTenantId],
    queryFn: async () => {
      if (!audit || !audit.deposito_id) {
        return [];
      }

      const query = supabase
        .from('saldos_estoque')
        .select(
          `
          produto_id,
          lote,
          data_validade,
          quantidade,
          produtos (
            id,
            nome,
            unidade,
            ean,
            codigo,
            categorias_sistema!produtos_categoria_id_fkey (nome)
          )
        `
        )
        .eq('tenant_id', activeTenantId)
        .eq('deposito_id', audit.deposito_id)
        .gt('quantidade', 0)
        .order('id');

      // item que ficasse fora desta lista não seria contado e o ajuste sairia errado
      const { data, error } = await lerTudo<any>(query, { completo: true });
      if (error) {
        throw error;
      }

      const noEscopo = (data || []).filter((row: any) =>
        categoriaEntraNoInventario(audit.categoria, row.produtos?.categorias_sistema?.nome)
      );

      // A contagem é por LOTE: saldos_estoque tem uma linha só por produto e depósito, então lote e
      // validade não apareciam. Os lotes vêm do razão; o que não tem lote fica na linha "GERAL".
      const { data: lotes } = await supabase.rpc('get_lotes_estoque', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: null,
        p_produto_id: null,
      });
      const lotesDoDeposito = ((lotes || []) as any[]).filter(
        (l) => l.deposito_id === audit.deposito_id && Number(l.quantidade) > 0
      );
      const linhas: any[] = [];
      for (const row of noEscopo as any[]) {
        const doProduto = lotesDoDeposito.filter((l) => l.produto_id === row.produto_id);
        let somaLotes = 0;
        for (const l of doProduto) {
          somaLotes += Number(l.quantidade);
          linhas.push({
            ...row,
            lote: l.lote,
            data_validade: l.validade,
            quantidade: Number(l.quantidade),
          });
        }
        const semLote = Number(row.quantidade) - somaLotes;
        if (doProduto.length === 0 || semLote > 0.0001) {
          linhas.push({
            ...row,
            lote: 'GERAL',
            data_validade: null,
            quantidade: doProduto.length === 0 ? Number(row.quantidade) : semLote,
          });
        }
      }
      return linhas;
    },
    enabled: isOpen && !!audit && !!activeTenantId,
  });

  // Contagem já salva neste inventário (reabrir não perde o que foi contado).
  const { data: contagemSalva } = useQuery({
    queryKey: ['audit_contagem_salva', audit?.id, activeTenantId, isOpen],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('auditoria_itens')
        .select(
          'produto_id, lote, data_validade, quantidade_encontrada, produtos ( nome, unidade, ean, codigo )'
        )
        .eq('tenant_id', activeTenantId)
        .eq('auditoria_id', audit.id);
      if (error) {
        throw error;
      }
      return (data || []) as any[];
    },
    enabled: isOpen && !!audit && !!activeTenantId,
    staleTime: 0,
  });
  const [recarregou, setRecarregou] = useState<string | null>(null);
  useEffect(() => {
    if (!isOpen || !audit || !contagemSalva || isLoadingExpected) {
      return;
    }
    if (recarregou === audit.id) {
      return;
    }
    // Carrega UMA vez a contagem salva no servidor (marca por auditoria acima evita laço).
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setRecarregou(audit.id);
    if (contagemSalva.length === 0) {
      return;
    }
    const salvos: Record<
      string,
      { quantidade: string; confirmado_zero: boolean; is_extra: boolean }
    > = {};
    const chavesEsperadas = new Set(
      expectedItems.map((e: any) => `${e.produto_id}|${e.lote || 'GERAL'}`)
    );
    const extras: any[] = [];
    for (const r of contagemSalva) {
      const lote = r.lote || 'GERAL';
      const key = `${r.produto_id}|${lote}`;
      const qtd = Number(r.quantidade_encontrada || 0);
      salvos[key] = {
        quantidade: qtd > 0 ? String(qtd) : '',
        confirmado_zero: qtd === 0,
        is_extra: !chavesEsperadas.has(key),
      };
      if (!chavesEsperadas.has(key)) {
        extras.push({
          produto_id: r.produto_id,
          nome: r.produtos?.nome || 'Produto',
          unidade: r.produtos?.unidade || 'UN',
          ean: r.produtos?.ean ?? null,
          codigo: r.produtos?.codigo ?? null,
          lote,
          data_validade: r.data_validade,
        });
      }
    }
    setCounts(salvos);
    setExtraItems(extras);
    toast('Contagem salva anteriormente foi carregada.', { icon: '💾' });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, audit, contagemSalva, isLoadingExpected]);

  // Reseta o estado local ao abrir/trocar a auditoria (ajuste durante o render)
  const [prevOpenAudit, setPrevOpenAudit] = useState<{ isOpen: boolean; audit: any }>({
    isOpen,
    audit,
  });
  if (prevOpenAudit.isOpen !== isOpen || prevOpenAudit.audit !== audit) {
    setPrevOpenAudit({ isOpen, audit });
    if (isOpen) {
      setCounts({});
      setExtraItems([]);
      setSearchTerm('');
      setBuscandoExtra(false);
      setRecarregou(null);
      setRevisando(false);
      setMotivos({});
      setEmb({});
    }
  }

  const allItems = useMemo(() => {
    const list = expectedItems.map((e: any) => ({
      key: `${e.produto_id}|${e.lote || 'GERAL'}`,
      produto_id: e.produto_id,
      nome: e.produtos?.nome || 'Desconhecido',
      unidade: e.produtos?.unidade || 'UN',
      ean: e.produtos?.ean ?? null,
      codigo: e.produtos?.codigo ?? null,
      lote: e.lote || 'GERAL',
      data_validade: e.data_validade,
      is_extra: false,
    }));

    extraItems.forEach((e) => {
      list.push({
        key: `${e.produto_id}|${e.lote || 'GERAL'}`,
        produto_id: e.produto_id,
        nome: e.nome,
        unidade: e.unidade,
        ean: e.ean ?? null,
        codigo: e.codigo ?? null,
        lote: e.lote || 'GERAL',
        data_validade: e.data_validade,
        is_extra: true,
      });
    });

    return list.sort((a, b) => a.nome.localeCompare(b.nome));
  }, [expectedItems, extraItems]);

  const idsProdutos = useMemo(
    () => Array.from(new Set(allItems.map((i) => i.produto_id))),
    [allItems]
  );
  const { data: embalagens = [] } = useQuery({
    queryKey: ['audit_embalagens', audit?.id, idsProdutos.join(',')],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('produto_embalagens')
        .select('id, produto_id, descricao, fator')
        .in('produto_id', idsProdutos);
      // Sem permissão de leitura, a contagem segue só na unidade do produto.
      return error ? [] : ((data || []) as any[]);
    },
    enabled: isOpen && idsProdutos.length > 0,
  });

  const imprimirFolha = () => {
    const html = folhaContagemHtml(
      {
        deposito: depositoNome || 'Depósito',
        categoria: audit?.categoria || 'Todas',
        data: formatDateBR(audit?.data || hojeBrasilia()),
      },
      allItems.map((i) => ({
        nome: i.nome,
        unidade: i.unidade,
        lote: i.lote,
        validade: i.data_validade,
      }))
    );
    const w = window.open('', '_blank');
    if (!w) {
      toast.error('O navegador bloqueou a janela de impressão. Libere pop-ups e tente de novo.');
      return;
    }
    w.document.write(html);
    w.document.close();
    w.focus();
    w.print();
  };

  const filteredItems = useMemo(() => {
    if (!searchTerm) {
      return allItems;
    }
    return allItems.filter(
      (item) =>
        item.nome.toLowerCase().includes(searchTerm.toLowerCase()) ||
        item.lote.toLowerCase().includes(searchTerm.toLowerCase())
    );
  }, [allItems, searchTerm]);

  const updateCount = (key: string, field: 'quantidade' | 'confirmado_zero', value: any) => {
    setCounts((prev) => {
      const curr = prev[key] || { quantidade: '', confirmado_zero: false, is_extra: false };
      return {
        ...prev,
        [key]: { ...curr, [field]: value },
      };
    });
  };

  const opcoesExtra = useMemo(() => {
    const jaNaLista = new Set(allItems.map((i) => i.produto_id));
    return produtosDoEscopo
      .filter((p: any) => !jaNaLista.has(p.id))
      .map((p: any) => ({ value: p.id, label: `${p.nome} (${p.unidade || 'un'})` }));
  }, [produtosDoEscopo, allItems]);

  const handleAddExtra = (produtoId: string) => {
    const produto = produtosDoEscopo.find((p: any) => p.id === produtoId);
    if (!produto) {
      return;
    }
    setExtraItems((prev) =>
      prev.some((e) => e.produto_id === produto.id)
        ? prev
        : [
            ...prev,
            {
              produto_id: produto.id,
              nome: produto.nome,
              unidade: produto.unidade || 'UN',
              ean: produto.ean ?? null,
              codigo: produto.codigo ?? null,
              lote: 'GERAL',
              data_validade: null,
            },
          ]
    );
    setBuscandoExtra(false);
  };

  // Leitor de código na contagem: cada leitura soma 1 na linha do produto. Produto com mais de um
  // lote filtra a lista, para a pessoa informar a quantidade no lote certo.
  const [ultimaLeitura, setUltimaLeitura] = useState<string | null>(null);
  const aoLerCodigo = (codigo: string) => {
    const achados = allItems.filter(
      (i) => codigosIguais(i.ean, codigo) || codigosIguais(i.codigo, codigo)
    );
    if (achados.length === 0) {
      setUltimaLeitura(`Código ${codigo} não está nesta contagem. Use + para item extra.`);
      toast.error(`Código ${codigo} não está nesta contagem.`);
      return;
    }
    if (achados.length > 1) {
      setSearchTerm(achados[0].nome);
      setUltimaLeitura(
        `${achados[0].nome} tem ${quantos(achados.length, 'lote', 'lotes')}: informe a quantidade no lote.`
      );
      return;
    }
    const item = achados[0];
    const novo = (Number(counts[item.key]?.quantidade) || 0) + 1;
    setCounts((prev) => {
      const curr = prev[item.key] || {
        quantidade: '',
        confirmado_zero: false,
        is_extra: item.is_extra,
      };
      return { ...prev, [item.key]: { ...curr, quantidade: String(novo), confirmado_zero: false } };
    });
    setSearchTerm('');
    setUltimaLeitura(`${item.nome}: ${novo} ${item.unidade}`);
  };

  const handleRemoveExtra = (key: string, produtoId: string) => {
    setExtraItems((prev) => prev.filter((e) => e.produto_id !== produtoId));
    setCounts((prev) => {
      const { [key]: _removido, ...resto } = prev;
      return resto;
    });
  };

  const executeAuditMutation = useMutation({
    mutationFn: async (payload: any[]) => {
      const { data, error } = await supabase.rpc('execute_audit_count', {
        p_auditoria_id: audit.id,
        p_tenant_id: activeTenantId,
        p_itens: payload,
      });
      if (error) {
        throw error;
      }
      return data;
    },
    onSuccess: async () => {
      queryClient.invalidateQueries({ queryKey: ['audits'] });
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      const { data } = await supabase
        .from('auditorias_estoque')
        .select('status')
        .eq('id', audit.id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      toast.success(
        data?.status === 'counted'
          ? 'Contagem enviada: o estoque só será ajustado depois da aprovação.'
          : 'Auditoria concluída com sucesso!'
      );
      setRevisando(false);
      onClose();
    },
    onError: (err: any) => {
      const msg = String(err?.message || '');
      toast.error(
        msg.includes('INVENTARIO_VAZIO')
          ? 'Nenhum item foi contado: o inventário não pode ser concluído vazio.'
          : `Erro ao finalizar: ${msg.replace(/^[A-Z_]+:\s*/, '')}`
      );
    },
  });

  const montarItens = (somenteContados: boolean) =>
    allItems
      .filter((item) => {
        const st = counts[item.key];
        return !somenteContados || (st && (st.confirmado_zero || st.quantidade !== ''));
      })
      .map((item) => {
        const state = counts[item.key] || { quantidade: '0', confirmado_zero: true };
        const qty =
          state.confirmado_zero || state.quantidade === '' ? 0 : parseFloat(state.quantidade);
        return {
          produto_id: item.produto_id,
          lote: item.lote === 'GERAL' ? null : item.lote,
          data_validade: item.data_validade,
          quantidade_encontrada: qty,
          motivo: motivos[item.key]?.motivo || null,
          motivo_detalhe: motivos[item.key]?.detalhe || null,
        };
      });

  const saldoDeItem = (key: string) =>
    Number(
      (expectedItems as any[]).find((x) => `${x.produto_id}|${x.lote || 'GERAL'}` === key)
        ?.quantidade || 0
    );
  const calcDivergentes = () =>
    allItems
      .map((item) => {
        const st = counts[item.key];
        const contado =
          !st || st.confirmado_zero || st.quantidade === '' ? 0 : parseFloat(st.quantidade);
        return { item, sistema: saldoDeItem(item.key), contado };
      })
      .filter((d) => Math.abs(d.contado - d.sistema) > 0.0001);
  const ajustaEstoque = audit?.ajuste_automatico !== false;

  const handleSalvarParcial = async () => {
    const itens = montarItens(true);
    if (itens.some((i) => !(i.quantidade_encontrada >= 0))) {
      toast.error('Há quantidade inválida na contagem.');
      return;
    }
    setSalvando(true);
    const { data, error } = await supabase.rpc('salvar_contagem_parcial', {
      p_auditoria_id: audit.id,
      p_tenant_id: activeTenantId,
      p_itens: itens,
    });
    setSalvando(false);
    if (error) {
      toast.error(`Não foi possível salvar a contagem: ${error.message}`);
      return;
    }
    queryClient.invalidateQueries({ queryKey: ['audit_contagem_salva'] });
    toast.success(
      `Contagem salva (${quantos(data ?? itens.length, 'item', 'itens')}). Você pode continuar depois.`
    );
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (isLoadingExpected) {
      toast.error('Aguarde a lista de itens terminar de carregar.');
      return;
    }
    // Todos os itens (os esperados e os extras) precisam de contagem. Lista vazia não conclui:
    // antes o inventário fechava com 100% de acuracidade sem nada contado.
    const problema = validarContagem(allItems, counts);
    if (problema) {
      toast.error(problema);
      return;
    }

    const payload = montarItens(false);

    // Revisão antes de aplicar: o que divergiu do saldo do sistema. É a chance de recontar os
    // itens divergentes (a contagem cega só revela a diferença aqui).
    const divergentes = calcDivergentes();
    if (divergentes.length > 0 && ajustaEstoque) {
      // Ajuste de estoque exige motivo por item: primeiro clique abre a revisão, o segundo envia.
      if (!revisando) {
        setRevisando(true);
        toast('Informe o motivo de cada divergência e confirme de novo.', { icon: '📝' });
        return;
      }
      const faltando = divergentes.find((d) => {
        const m = motivos[d.item.key];
        return !m?.motivo || (m.motivo === 'outro' && !m.detalhe?.trim());
      });
      if (faltando) {
        toast.error(
          `Informe o motivo da divergência de "${faltando.item.nome}"${
            motivos[faltando.item.key]?.motivo === 'outro' ? ' (descreva em "outro")' : ''
          }.`
        );
        return;
      }
    } else if (divergentes.length > 0) {
      const lista = divergentes
        .slice(0, 8)
        .map(
          (d) =>
            `${d.item.nome}${d.item.lote !== 'GERAL' ? ` (lote ${d.item.lote})` : ''}: sistema ${d.sistema}, contado ${d.contado} ${d.item.unidade}`
        )
        .join(' • ');
      const ok = await confirm({
        title: concordar(`${divergentes.length} item(ns) divergem do sistema`),
        description: `${lista}${divergentes.length > 8 ? ' • ...' : ''}. Este inventário é só conferência: o estoque não será alterado. Quer recontar antes?`,
        confirmText: 'Confirmar contagem',
        cancelText: 'Recontar',
        variant: 'warning',
      });
      if (!ok) {
        return;
      }
    }

    setLoading(true);
    executeAuditMutation.mutate(payload, {
      onSettled: () => setLoading(false),
    });
  };

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title={`Executar: ${audit?.titulo}`}
      subtitle={`Depósito: ${depositoNome || '—'} | ${audit?.categoria || 'Todos os Itens'}`}
      icon={ClipboardCheck}
      loading={loading}
      submitLabel={
        audit?.ajuste_automatico === false
          ? 'Finalizar Conferência'
          : revisando
            ? 'Confirmar e Enviar para Aprovação'
            : 'Finalizar Contagem'
      }
    >
      {revisando && ajustaEstoque && (
        <div
          style={{
            border: '1px solid #f59e0b',
            background: '#fffbeb',
            borderRadius: 10,
            padding: 12,
            marginBottom: 16,
          }}
        >
          <strong style={{ fontSize: 13 }}>
            Divergências: diga o motivo de cada uma. O estoque só é ajustado depois da aprovação.
          </strong>
          {calcDivergentes().map((d) => (
            <div
              key={d.item.key}
              style={{
                display: 'flex',
                gap: 8,
                alignItems: 'center',
                marginTop: 8,
                flexWrap: 'wrap',
              }}
            >
              <span style={{ flex: '1 1 220px', fontSize: 12 }}>
                {d.item.nome}
                {d.item.lote !== 'GERAL' ? ` (lote ${d.item.lote})` : ''}: sistema {d.sistema},
                contado {d.contado} {d.item.unidade}
              </span>
              <select
                className="tauze-input"
                style={{ flex: '0 0 200px', height: 36 }}
                value={motivos[d.item.key]?.motivo || ''}
                onChange={(e) =>
                  setMotivos((prev) => ({
                    ...prev,
                    [d.item.key]: {
                      motivo: e.target.value,
                      detalhe: prev[d.item.key]?.detalhe || '',
                    },
                  }))
                }
              >
                <option value="">Motivo...</option>
                <option value="erro_lancamento">Erro de lançamento</option>
                <option value="quebra">Quebra</option>
                <option value="vencimento">Vencimento</option>
                <option value="furto_extravio">Furto ou extravio</option>
                <option value="sobra_medida">Sobra de medida</option>
                <option value="outro">Outro</option>
              </select>
              {motivos[d.item.key]?.motivo === 'outro' && (
                <input
                  className="tauze-input"
                  style={{ flex: '1 1 160px', height: 36 }}
                  placeholder="Descreva"
                  value={motivos[d.item.key]?.detalhe || ''}
                  onChange={(e) =>
                    setMotivos((prev) => ({
                      ...prev,
                      [d.item.key]: { motivo: 'outro', detalhe: e.target.value },
                    }))
                  }
                />
              )}
            </div>
          ))}
        </div>
      )}
      <div
        className="tauze-controls-row"
        style={{ padding: 0, border: 'none', marginBottom: '16px' }}
      >
        <div className="tauze-search-wrapper" style={{ flex: 1 }}>
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por produto ou lote..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>
        <LeitorCodigoBarras continuo onCodigo={aoLerCodigo} ultimoResultado={ultimaLeitura} />
        <button
          type="button"
          className="icon-btn-secondary"
          onClick={() => setBuscandoExtra((v) => !v)}
          title="Adicionar Item Extra"
        >
          <Plus size={20} />
        </button>
        <button
          type="button"
          className="icon-btn-secondary"
          onClick={handleSalvarParcial}
          disabled={salvando}
          title="Salvar a contagem até aqui e continuar depois"
          style={{ width: 'auto', padding: '0 14px', fontWeight: 700 }}
        >
          {salvando ? 'Salvando...' : 'Salvar contagem'}
        </button>
        <button
          type="button"
          className="icon-btn-secondary"
          onClick={imprimirFolha}
          disabled={allItems.length === 0}
          title="Imprimir folha de contagem às cegas (sem o saldo do sistema)"
          style={{ width: 'auto', padding: '0 14px', fontWeight: 700 }}
        >
          <Printer size={16} /> Imprimir folha
        </button>
      </div>

      {buscandoExtra && (
        <div style={{ marginBottom: '16px' }}>
          <label className="tauze-label">Item encontrado no depósito sem saldo no sistema</label>
          <SearchableSelect
            value=""
            onChange={(val: any) => handleAddExtra(val)}
            options={opcoesExtra}
            placeholder="Busque o produto pelo nome..."
          />
        </div>
      )}

      <div
        style={{
          display: 'flex',
          alignItems: 'flex-start',
          gap: '12px',
          padding: '12px',
          borderRadius: '8px',
          background: '#fff7ed',
          border: '1px solid #ffedd5',
          marginBottom: '16px',
        }}
      >
        <AlertTriangle size={20} style={{ color: '#ea580c', flexShrink: 0 }} />
        <p style={{ margin: 0, fontSize: '12px', lineHeight: 1.5, color: '#9a3412' }}>
          <strong>Atenção:</strong> Você deve preencher a quantidade física real encontrada para
          todos os itens. Se um item não for encontrado, marque a caixa "Estoque zero". Não deixe
          itens em branco. Achou um produto que não está na lista? Inclua pelo botão "+".
        </p>
      </div>

      <div style={{ overflowX: 'auto' }}>
        <table style={{ width: '100%', borderCollapse: 'collapse', textAlign: 'left' }}>
          <thead>
            <tr>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                Produto
              </th>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                Lote / val.
              </th>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                Qtd física
              </th>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                  width: '110px',
                }}
              >
                ESTOQUE ZERO?
              </th>
            </tr>
          </thead>
          <tbody>
            {isLoadingExpected ? (
              <tr>
                <td colSpan={4} style={{ padding: '24px', textAlign: 'center', color: '#64748b' }}>
                  Carregando itens esperados...
                </td>
              </tr>
            ) : filteredItems.length === 0 ? (
              <tr>
                <td colSpan={4} style={{ padding: '24px', textAlign: 'center', color: '#64748b' }}>
                  {searchTerm
                    ? 'Nenhum item encontrado para a busca.'
                    : 'Nenhum item com saldo neste depósito para a categoria escolhida. Inclua pelo botão "+" o que for encontrado na contagem.'}
                </td>
              </tr>
            ) : (
              filteredItems.map((item) => {
                const state = counts[item.key] || { quantidade: '', confirmado_zero: false };
                const isZeroed = state.confirmado_zero;
                return (
                  <tr
                    key={item.key}
                    style={{
                      background: isZeroed ? '#f8fafc' : 'transparent',
                      opacity: isZeroed ? 0.7 : 1,
                    }}
                  >
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div
                        style={{
                          fontWeight: 600,
                          fontSize: '13px',
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        {item.nome}
                      </div>
                      {item.is_extra && (
                        <span
                          style={{
                            fontSize: '10px',
                            color: '#3b82f6',
                            background: '#eff6ff',
                            padding: '2px 6px',
                            borderRadius: '4px',
                          }}
                        >
                          Extra
                        </span>
                      )}
                      {item.is_extra && (
                        <button
                          type="button"
                          onClick={() => handleRemoveExtra(item.key, item.produto_id)}
                          style={{
                            marginLeft: '8px',
                            fontSize: '10px',
                            color: '#dc2626',
                            background: 'transparent',
                            border: 'none',
                            cursor: 'pointer',
                            textDecoration: 'underline',
                          }}
                        >
                          remover
                        </button>
                      )}
                    </td>
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div style={{ fontSize: '12px', color: 'hsl(var(--text-main))' }}>
                        {item.lote}
                      </div>
                      <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                        {formatDateBR(item.data_validade, 'Sem Validade')}
                      </div>
                    </td>
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                        <CampoNumero
                          casas={4}
                          milharComPonto
                          min="0"
                          disabled={isZeroed}
                          value={state.quantidade}
                          onChange={(e) => updateCount(item.key, 'quantidade', e.target.value)}
                          className="tauze-input"
                          style={{
                            width: '100px',
                            margin: 0,
                            padding: '4px 8px',
                            background: isZeroed ? '#f1f5f9' : 'white',
                          }}
                          placeholder="Qtd..."
                        />
                        <span
                          style={{
                            fontSize: '11px',
                            color: 'hsl(var(--text-muted))',
                            fontWeight: 800,
                          }}
                        >
                          {item.unidade}
                        </span>
                      </div>
                      {!isZeroed &&
                        (() => {
                          const opcoes = embalagens.filter(
                            (x: any) => x.produto_id === item.produto_id
                          );
                          if (opcoes.length === 0) {
                            return null;
                          }
                          const atual = emb[item.key] || { id: '', qtd: '' };
                          const aplicar = (id: string, qtdTxt: string) => {
                            setEmb((prev) => ({ ...prev, [item.key]: { id, qtd: qtdTxt } }));
                            const o = opcoes.find((x: any) => x.id === id);
                            const total = o ? qtdPorEmbalagem(qtdTxt, Number(o.fator)) : null;
                            if (total !== null) {
                              updateCount(item.key, 'quantidade', String(total));
                            }
                          };
                          return (
                            <div
                              style={{
                                display: 'flex',
                                gap: 6,
                                marginTop: 6,
                                alignItems: 'center',
                              }}
                            >
                              <select
                                className="tauze-input"
                                aria-label="Contar por embalagem"
                                value={atual.id}
                                onChange={(e) => aplicar(e.target.value, atual.qtd)}
                                style={{ width: 130, margin: 0, padding: '2px 6px', fontSize: 11 }}
                              >
                                <option value="">Contar por embalagem…</option>
                                {opcoes.map((o: any) => (
                                  <option key={o.id} value={o.id}>
                                    {o.descricao} (×{Number(o.fator)})
                                  </option>
                                ))}
                              </select>
                              {atual.id && (
                                <CampoNumero
                                  casas={4}
                                  milharComPonto
                                  min="0"
                                  aria-label="Quantidade de embalagens"
                                  placeholder="Qtd. emb."
                                  value={atual.qtd}
                                  onChange={(e) => aplicar(atual.id, e.target.value)}
                                  className="tauze-input"
                                  style={{ width: 80, margin: 0, padding: '2px 6px', fontSize: 11 }}
                                />
                              )}
                            </div>
                          );
                        })()}
                    </td>
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                        textAlign: 'center',
                      }}
                    >
                      <div
                        style={{
                          cursor: 'pointer',
                          display: 'flex',
                          justifyContent: 'center',
                          alignItems: 'center',
                        }}
                        onClick={() => {
                          updateCount(item.key, 'confirmado_zero', !isZeroed);
                          if (!isZeroed) {
                            updateCount(item.key, 'quantidade', ''); // clear input when marked as zero
                          }
                        }}
                      >
                        {isZeroed ? (
                          <CheckSquare size={20} color="#10b981" />
                        ) : (
                          <Square size={20} color="#cbd5e1" />
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })
            )}
          </tbody>
        </table>
      </div>
    </SidePanel>
  );
};
