import { useConfigFiscal } from '../../hooks/useConfigFiscal';
import { SugestoesDeMunicipio } from '../../components/Forms/SugestoesDeMunicipio';
import { confirmar } from '../../lib/dialogos';
import React, { useEffect, useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useNavigate } from 'react-router-dom';
import { FileSignature, Pencil, Plus, Trash2, X } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { usePrecoPraca } from '../../hooks/useMercado';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { FonteRodape } from './components/FonteRodape';
import {
  AVISO_SEM_BASE,
  descreverPrecoPraca,
  referenciaDaPraca,
  valorAVista,
} from '../../lib/precoPraca';
import {
  diferencialPorComprador,
  freteDaArroba,
  precoComBonificacao,
  valorLiquido,
  type OfertaHistorico,
} from '../../lib/ofertasMercado';
import {
  dataBR,
  dataLocalISO,
  formatarCotacao,
  hojeISO,
  lerNumeroBR,
} from '../../lib/marketIndicators';
import { CampoNumero } from '../../components/Form/CampoNumero';

interface OfertaRow extends OfertaHistorico {
  id: string;
  praca: string | null;
  unidade: string;
  validade: string | null;
  observacao: string | null;
  padrao: string | null;
  livre_de_retencao: boolean;
  escala_dias: number | null;
  contrato_id?: string | null;
}

const CATEGORIAS: { id: string; rotulo: string; unidade: string }[] = [
  { id: 'BOI_GORDO', rotulo: 'Boi gordo', unidade: 'R$/@' },
  { id: 'VACA_GORDA', rotulo: 'Vaca gorda', unidade: 'R$/@' },
  { id: 'NOVILHA', rotulo: 'Novilha', unidade: 'R$/@' },
  { id: 'BEZERRO', rotulo: 'Bezerro', unidade: 'R$/cab.' },
  { id: 'MILHO', rotulo: 'Milho', unidade: 'R$/saca' },
];

const PADROES: { id: string; rotulo: string }[] = [
  { id: 'COMUM', rotulo: 'Comum' },
  { id: 'CHINA', rotulo: 'Boi China' },
  { id: 'OUTRO', rotulo: 'Outro' },
];

const rotuloCategoria = (id: string) => CATEGORIAS.find((c) => c.id === id)?.rotulo ?? id;
const rotuloPadrao = (id: string | null) => PADROES.find((p) => p.id === id)?.rotulo ?? '';

const campo: React.CSSProperties = {
  display: 'flex',
  flexDirection: 'column',
  gap: 4,
  fontSize: '0.8rem',
  color: 'hsl(var(--text-muted))',
};
const entrada: React.CSSProperties = {
  padding: '8px 10px',
  borderRadius: 8,
  border: '1px solid hsl(var(--border, 0 0% 85%))',
  background: 'transparent',
  color: 'hsl(var(--text-main))',
  fontSize: '0.9rem',
};

/** Oferta vale hoje? (sem validade, vale; com validade, vale até o dia inclusive.) */
const estaVigente = (o: OfertaRow, hoje: string) => !o.validade || o.validade >= hoje;

const lerFrete = (chave: string): string => {
  try {
    return localStorage.getItem(chave) ?? '';
  } catch {
    return '';
  }
};

export const MarketOfertas: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const navigate = useNavigate();
  const podeCriar = can('mercado', 'write');
  const podeExcluir = can('mercado', 'delete');
  const podeVender = can('comercial_pedidos', 'write');
  const { data: precoPraca } = usePrecoPraca();
  const taxaMes = Number(precoPraca?.taxa_mensal_pct ?? 1);

  const [editandoId, setEditandoId] = useState<string | null>(null);
  const [comprador, setComprador] = useState('');
  const [parceiroId, setParceiroId] = useState('');
  const [praca, setPraca] = useState('');
  const [categoria, setCategoria] = useState('BOI_GORDO');
  const [precoTxt, setPrecoTxt] = useState('');
  const [prazo, setPrazo] = useState('0');
  const [dataOferta, setDataOferta] = useState(hojeISO());
  const [validade, setValidade] = useState('');
  const [padrao, setPadrao] = useState('');
  const [livreDeRetencao, setLivreDeRetencao] = useState(true);
  const [distanciaTxt, setDistanciaTxt] = useState('');
  const [escalaTxt, setEscalaTxt] = useState('');
  const [obs, setObs] = useState('');
  const [bonusTxt, setBonusTxt] = useState('');
  const [soVigentes, setSoVigentes] = useState(true);

  // frete para o valor líquido: padrão da empresa; o aparelho guarda o último valor digitado
  const { config } = useConfigFiscal();
  const chaveFrete = `mercado_ofertas_frete_${activeTenantId}`;
  const [reaisKmTxt, setReaisKmTxt] = useState(() => lerFrete(`${chaveFrete}_km`));
  const [arrobasCargaTxt, setArrobasCargaTxt] = useState(() => lerFrete(`${chaveFrete}_arr`));
  useEffect(() => {
    try {
      localStorage.setItem(`${chaveFrete}_km`, reaisKmTxt);
      localStorage.setItem(`${chaveFrete}_arr`, arrobasCargaTxt);
    } catch {
      // sem armazenamento: o frete só vale nesta tela
    }
  }, [chaveFrete, reaisKmTxt, arrobasCargaTxt]);
  // padrão da empresa (some sem erro enquanto a tabela não existir no banco)
  const { data: fretePadrao } = useQuery({
    queryKey: ['mercado_frete_padrao', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('mercado_frete_padrao')
        .select('reais_por_km, arrobas_por_carga')
        .eq('tenant_id', activeTenantId!)
        .maybeSingle();
      return { disponivel: !error, linha: error ? null : data };
    },
  });
  // aplica o padrão quando ele chega (ou muda), ajustando o estado durante o render
  const [padraoAplicado, setPadraoAplicado] = useState('');
  const l = fretePadrao?.linha;
  const chavePadrao = l ? `${l.reais_por_km}|${l.arrobas_por_carga}` : '';
  if (l && chavePadrao !== padraoAplicado) {
    setPadraoAplicado(chavePadrao);
    if (l.reais_por_km) {
      setReaisKmTxt(String(l.reais_por_km).replace('.', ','));
    }
    if (l.arrobas_por_carga) {
      setArrobasCargaTxt(String(l.arrobas_por_carga).replace('.', ','));
    }
  }

  // colunas novas (bonificação, oferta aceita): só aparecem quando já existem no banco
  const { data: temExtras = false } = useQuery({
    queryKey: ['market_ofertas_extras'],
    queryFn: async () => {
      const { error } = await supabase
        .from('market_ofertas')
        .select('bonificacao, contrato_id')
        .limit(1);
      return !error;
    },
  });
  const reaisKm = reaisKmTxt ? lerNumeroBR(reaisKmTxt) : null;
  const arrobasCarga = arrobasCargaTxt ? lerNumeroBR(arrobasCargaTxt) : null;
  const temFrete = !!reaisKm && !!arrobasCarga;

  const { data: ofertas = [], isLoading } = useQuery({
    queryKey: ['market_ofertas', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('market_ofertas')
        .select('*')
        .eq('tenant_id', activeTenantId!)
        .order('data_oferta', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(200);
      if (error) {
        throw error;
      }
      return (data ?? []).map((o: any) => ({
        ...o,
        preco: Number(o.preco),
        distancia_km: o.distancia_km === null ? null : Number(o.distancia_km),
      })) as OfertaRow[];
    },
  });

  const { data: parceiros = [] } = useQuery({
    queryKey: ['market_ofertas_parceiros', activeTenantId],
    enabled: !!activeTenantId && podeCriar,
    queryFn: async () => {
      const { data } = await supabase
        .from('parceiros')
        .select('id, nome, fantasia, status')
        .eq('tenant_id', activeTenantId!)
        .or('is_customer.eq.true,is_supplier.eq.true')
        .order('nome');
      return (data ?? []).filter(
        (p: any) => String(p.status || 'ATIVO').toUpperCase() === 'ATIVO'
      ) as { id: string; nome: string; fantasia: string | null }[];
    },
  });

  // indicador dos últimos 90 dias (e um pouco antes, para a oferta do primeiro dia achar a cotação)
  const { data: cotacoes = [] } = useQuery({
    queryKey: ['market_ofertas_indicador_90d'],
    queryFn: async () => {
      const d = new Date();
      d.setDate(d.getDate() - 100);
      const { data } = await supabase
        .from('vw_mercado_cotacoes')
        .select('date, value')
        .eq('indicator', 'boi_gordo_cepea')
        .eq('principal', true)
        .gte('date', dataLocalISO(d))
        .order('date');
      return (data ?? []).map((c: any) => ({ date: c.date as string, value: Number(c.value) }));
    },
  });

  const limparForm = () => {
    setEditandoId(null);
    setComprador('');
    setParceiroId('');
    setPraca('');
    setPrecoTxt('');
    setPrazo('0');
    setValidade('');
    setPadrao('');
    setLivreDeRetencao(true);
    setDistanciaTxt('');
    setEscalaTxt('');
    setObs('');
    setBonusTxt('');
  };

  const editar = (o: OfertaRow & { parceiro_id?: string | null }) => {
    setEditandoId(o.id);
    setComprador(o.comprador);
    setParceiroId(o.parceiro_id ?? '');
    setPraca(o.praca ?? '');
    setCategoria(o.categoria);
    setPrecoTxt(String(o.preco).replace('.', ','));
    setPrazo(String(o.prazo_dias));
    setDataOferta(o.data_oferta);
    setValidade(o.validade ?? '');
    setPadrao(o.padrao ?? '');
    setLivreDeRetencao(o.livre_de_retencao !== false);
    setDistanciaTxt(o.distancia_km ? String(o.distancia_km).replace('.', ',') : '');
    setEscalaTxt(
      o.escala_dias !== null && o.escala_dias !== undefined ? String(o.escala_dias) : ''
    );
    setObs(o.observacao ?? '');
    setBonusTxt(o.bonificacao ? String(o.bonificacao).replace('.', ',') : '');
    window.scrollTo({ top: 0, behavior: 'smooth' });
  };

  const salvar = useMutation({
    mutationFn: async () => {
      const preco = lerNumeroBR(precoTxt);
      if (!comprador.trim()) {
        throw new Error('Informe o comprador ou frigorífico.');
      }
      if (!preco || preco <= 0) {
        throw new Error('Informe um preço maior que zero.');
      }
      const prazoNum = Number(prazo);
      if (!Number.isInteger(prazoNum) || prazoNum < 0 || prazoNum > 365) {
        throw new Error('O prazo de pagamento deve ser de 0 a 365 dias.');
      }
      if (validade && validade < dataOferta) {
        throw new Error('A validade não pode ser anterior à data da oferta.');
      }
      const distancia = distanciaTxt.trim() ? lerNumeroBR(distanciaTxt) : null;
      if (distancia !== null && (!(distancia >= 0) || distancia > 5000)) {
        throw new Error('A distância deve ficar entre 0 e 5.000 km.');
      }
      const escala = escalaTxt.trim() ? Number(escalaTxt) : null;
      if (escala !== null && (!Number.isInteger(escala) || escala < 0 || escala > 180)) {
        throw new Error('A escala de abate deve ser de 0 a 180 dias.');
      }
      const bonus = bonusTxt.trim() ? lerNumeroBR(bonusTxt) : null;
      if (bonus !== null && !(bonus >= -100 && bonus <= 100)) {
        throw new Error('A bonificação ou desconto deve ficar entre −100 e 100.');
      }
      const corpo = {
        ...(temExtras ? { bonificacao: bonus } : {}),
        comprador: comprador.trim(),
        parceiro_id: parceiroId || null,
        praca: praca.trim() || null,
        categoria,
        preco,
        unidade: CATEGORIAS.find((c) => c.id === categoria)?.unidade ?? 'R$/@',
        prazo_dias: prazoNum,
        data_oferta: dataOferta,
        validade: validade || null,
        padrao: padrao || null,
        livre_de_retencao: livreDeRetencao,
        distancia_km: distancia,
        escala_dias: escala,
        observacao: obs.trim() || null,
      };
      const { error } = editandoId
        ? await supabase.from('market_ofertas').update(corpo).eq('id', editandoId)
        : await supabase.from('market_ofertas').insert({ tenant_id: activeTenantId!, ...corpo });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success(editandoId ? 'Oferta atualizada.' : 'Oferta registrada.');
      limparForm();
      qc.invalidateQueries({ queryKey: ['market_ofertas'] });
      qc.invalidateQueries({ queryKey: ['market'] }); // a oferta entra no preço da praça
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const salvarFrete = useMutation({
    mutationFn: async () => {
      if ((reaisKm !== null && !(reaisKm > 0)) || (arrobasCarga !== null && !(arrobasCarga > 0))) {
        throw new Error('Informe valores de frete maiores que zero.');
      }
      const { error } = await supabase.from('mercado_frete_padrao').upsert({
        tenant_id: activeTenantId!,
        reais_por_km: reaisKm,
        arrobas_por_carga: arrobasCarga,
        updated_at: new Date().toISOString(),
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Frete padrão da empresa salvo.');
      qc.invalidateQueries({ queryKey: ['mercado_frete_padrao'] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('market_ofertas').delete().eq('id', id);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Oferta excluída.');
      qc.invalidateQueries({ queryKey: ['market_ofertas'] });
      qc.invalidateQueries({ queryKey: ['market'] }); // a oferta entra no preço da praça
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const hoje = hojeISO();
  const lista = useMemo(
    () => (soVigentes ? ofertas.filter((o) => estaVigente(o, hoje)) : ofertas),
    [ofertas, soVigentes, hoje]
  );

  // Melhor oferta vigente de boi gordo: a de maior valor líquido na fazenda (à vista, menos o frete).
  const retencaoPct = config?.funrural_aliquota_venda ?? null;
  const liquidoDe = (o: OfertaRow) => valorLiquido(o, taxaMes, reaisKm, arrobasCarga, retencaoPct);
  const melhor = useMemo(
    () =>
      ofertas
        .filter((o) => o.categoria === 'BOI_GORDO' && !o.contrato_id && estaVigente(o, hoje))
        .sort((a, b) => liquidoDe(b) - liquidoDe(a))[0],
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [ofertas, hoje, taxaMes, reaisKm, arrobasCarga, retencaoPct]
  );
  const referencia = referenciaDaPraca(precoPraca);
  const temBase = precoPraca?.base !== null && precoPraca?.base !== undefined;
  const nomeReferencia = temBase ? 'indicador ajustado à sua praça' : 'indicador de São Paulo';
  const melhorValor = melhor ? liquidoDe(melhor) : null;
  const spread = melhorValor !== null && referencia !== null ? melhorValor - referencia : null;

  const historico = useMemo(
    () => diferencialPorComprador(ofertas, cotacoes, taxaMes, hoje, 90),
    [ofertas, cotacoes, taxaMes, hoje]
  );

  const fecharNegocio = (o: OfertaRow & { parceiro_id?: string | null }) => {
    const p = new URLSearchParams({
      novo: '1',
      produto: rotuloCategoria(o.categoria),
      preco: String(precoComBonificacao(o)),
      unidade: o.unidade.replace('R$/', ''),
      prazo: String(o.prazo_dias),
    });
    if (temExtras) {
      p.set('oferta', o.id);
    }
    if (o.parceiro_id) {
      p.set('cliente', o.parceiro_id);
    }
    if (o.praca) {
      p.set('praca', o.praca);
    }
    navigate(`/vendas/contrato?${p.toString()}`);
  };

  return (
    <div className="admin-intelligence-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Mercado', href: '/mercado/indicadores' }, { label: 'Ofertas' }]}
          />
          <h1 className="page-title">Preços dos compradores</h1>
          <p className="page-subtitle">
            O que frigoríficos e compradores da sua região oferecem, lançado pela equipe. Servem
            para negociar e comparar com o indicador, e entram no preço da sua praça. Só a sua conta
            enxerga estes lançamentos.
          </p>
        </div>
      </header>

      <section
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))',
          gap: 12,
          marginBottom: 20,
        }}
      >
        <div className="intelligence-panel premium-card" style={{ padding: 16 }}>
          <div style={{ fontSize: '0.8rem', color: 'hsl(var(--text-muted))' }}>
            {temFrete
              ? 'Melhor oferta vigente (boi gordo, líquido na fazenda)'
              : 'Melhor oferta vigente (boi gordo, a valor à vista)'}
          </div>
          <div style={{ fontSize: '1.6rem', fontWeight: 700 }}>
            {melhorValor !== null ? formatarCotacao(melhorValor) : '---'}
          </div>
          <div style={{ fontSize: '0.8rem' }}>
            {melhor
              ? `${melhor.comprador}${melhor.praca ? ` · ${melhor.praca}` : ''}${melhor.prazo_dias > 0 ? ` · ${melhor.prazo_dias} d, a valor à vista` : ''}`
              : 'Nenhuma oferta vigente'}
          </div>
        </div>
        <div className="intelligence-panel premium-card" style={{ padding: 16 }}>
          <div style={{ fontSize: '0.8rem', color: 'hsl(var(--text-muted))' }}>
            Preço da sua praça (boi gordo)
          </div>
          <div style={{ fontSize: '1.6rem', fontWeight: 700 }}>
            {formatarCotacao(precoPraca?.valor)}
          </div>
          <div style={{ fontSize: '0.8rem' }}>{descreverPrecoPraca(precoPraca)}</div>
        </div>
        <div className="intelligence-panel premium-card" style={{ padding: 16 }}>
          <div style={{ fontSize: '0.8rem', color: 'hsl(var(--text-muted))' }}>
            Melhor oferta contra o indicador
          </div>
          <div
            style={{
              fontSize: '1.6rem',
              fontWeight: 700,
              color: spread === null ? undefined : spread >= 0 ? '#16a34a' : '#dc2626',
            }}
          >
            {spread === null
              ? '---'
              : `${spread >= 0 ? '+' : '−'}${formatarCotacao(Math.abs(spread))}`}
          </div>
          <div style={{ fontSize: '0.8rem' }}>
            {spread === null
              ? 'Falta oferta ou cotação'
              : `${spread >= 0 ? 'Acima' : 'Abaixo'} do ${nomeReferencia} (${formatarCotacao(referencia)})`}
          </div>
        </div>
      </section>

      {precoPraca && !temBase && referencia !== null && (
        <p
          role="status"
          style={{ margin: '0 0 16px', fontSize: '0.85rem', color: '#b45309' }}
          data-testid="aviso-sem-base"
        >
          {precoPraca.fazenda_id
            ? `${AVISO_SEM_BASE} Informe a base no Painel do Mercado › Preço da sua praça.`
            : 'Escolha uma fazenda para comparar com o preço da praça dela.'}
        </p>
      )}

      <section className="intelligence-panel premium-card" style={{ marginBottom: 20 }}>
        <h3 style={{ margin: '0 0 4px' }}>Frete para o valor líquido</h3>
        <p style={{ margin: '0 0 12px', fontSize: '0.85rem', color: 'hsl(var(--text-muted))' }}>
          Frete por @ = distância da oferta × R$ por km ÷ @ por carga. Preencha para comparar
          frigoríficos perto e longe; sem isso, o líquido é igual ao valor à vista.
        </p>
        <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
          <label style={campo}>
            Frete (R$ por km)
            <input
              style={entrada}
              inputMode="decimal"
              placeholder="Ex.: 8,50"
              value={reaisKmTxt}
              onChange={(e) => setReaisKmTxt(e.target.value)}
              aria-label="Frete em reais por quilômetro"
            />
          </label>
          <label style={campo}>
            @ por carga
            <input
              style={entrada}
              inputMode="decimal"
              placeholder="Ex.: 320"
              value={arrobasCargaTxt}
              onChange={(e) => setArrobasCargaTxt(e.target.value)}
              aria-label="Arrobas por carga"
            />
          </label>
          {podeCriar && fretePadrao?.disponivel && (
            <button
              type="button"
              className="glass-btn secondary"
              style={{ alignSelf: 'flex-end' }}
              disabled={salvarFrete.isPending}
              onClick={() => salvarFrete.mutate()}
            >
              Salvar como padrão da empresa
            </button>
          )}
        </div>
      </section>

      {podeCriar && (
        <form
          className="intelligence-panel premium-card"
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(170px, 1fr))',
            gap: 12,
            alignItems: 'end',
            marginBottom: 20,
          }}
          onSubmit={(e) => {
            e.preventDefault();
            salvar.mutate();
          }}
        >
          <label style={campo}>
            Comprador cadastrado (opcional)
            <select
              style={entrada}
              value={parceiroId}
              aria-label="Comprador cadastrado"
              onChange={(e) => {
                setParceiroId(e.target.value);
                const p = parceiros.find((x) => x.id === e.target.value);
                if (p) {
                  setComprador(p.fantasia || p.nome);
                }
              }}
            >
              <option value="">Digitar o nome ao lado</option>
              {parceiros.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.fantasia || p.nome}
                </option>
              ))}
            </select>
          </label>
          <label style={campo}>
            Comprador / frigorífico
            <input
              style={entrada}
              value={comprador}
              onChange={(e) => setComprador(e.target.value)}
              maxLength={120}
            />
          </label>
          <label style={campo}>
            Praça (cidade/região)
            <input
              style={entrada}
              value={praca}
              onChange={(e) => setPraca(e.target.value)}
              maxLength={120}
              list="pracas-conhecidas"
            />
            {/* sugestões evitam grafias diferentes da mesma praça, que ficariam fora do preço */}
            <SugestoesDeMunicipio
              id="pracas-conhecidas"
              termo={praca}
              extras={[
                [precoPraca?.praca_nome, precoPraca?.praca_uf].filter(Boolean).join('-'),
                ...ofertas.map((o) => o.praca),
              ]}
            />
          </label>
          <label style={campo}>
            Categoria
            <select
              style={entrada}
              value={categoria}
              onChange={(e) => setCategoria(e.target.value)}
            >
              {CATEGORIAS.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.rotulo} ({c.unidade})
                </option>
              ))}
            </select>
          </label>
          <label style={campo}>
            Padrão do animal
            <select style={entrada} value={padrao} onChange={(e) => setPadrao(e.target.value)}>
              <option value="">Não informado</option>
              {PADROES.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.rotulo}
                </option>
              ))}
            </select>
          </label>
          <label style={campo}>
            Preço
            <input
              style={entrada}
              inputMode="decimal"
              placeholder="Ex.: 312,50"
              value={precoTxt}
              onChange={(e) => setPrecoTxt(e.target.value)}
            />
          </label>
          {temExtras && (
            <label style={campo}>
              Bonificação (+) ou desconto (−)
              <input
                style={entrada}
                inputMode="decimal"
                placeholder="Ex.: 5,00"
                value={bonusTxt}
                onChange={(e) => setBonusTxt(e.target.value)}
              />
            </label>
          )}
          <label style={{ ...campo, flexDirection: 'row', alignItems: 'center', gap: 8 }}>
            <input
              type="checkbox"
              checked={livreDeRetencao}
              onChange={(e) => setLivreDeRetencao(e.target.checked)}
            />
            Preço livre da contribuição sobre a comercialização (sem desconto)
          </label>
          <label style={campo}>
            Prazo (dias)
            <CampoNumero
              casas={0}
              className=""
              style={entrada}
              min={0}
              max={365}
              value={prazo}
              onChange={(e) => setPrazo(e.target.value)}
            />
          </label>
          <label style={campo}>
            Distância até o comprador (km)
            <input
              style={entrada}
              inputMode="decimal"
              placeholder="Opcional"
              value={distanciaTxt}
              onChange={(e) => setDistanciaTxt(e.target.value)}
            />
          </label>
          <label style={campo}>
            Escala de abate (dias de espera)
            <CampoNumero
              className=""
              style={entrada}
              min={0}
              max={180}
              placeholder="Opcional"
              value={escalaTxt}
              onChange={(e) => setEscalaTxt(e.target.value)}
            />
          </label>
          <label style={campo}>
            Data da oferta
            <input
              style={entrada}
              type="date"
              value={dataOferta}
              onChange={(e) => setDataOferta(e.target.value)}
            />
          </label>
          <label style={campo}>
            Válida até (opcional)
            <input
              style={entrada}
              type="date"
              value={validade}
              onChange={(e) => setValidade(e.target.value)}
            />
          </label>
          <label style={campo}>
            Observação
            <input
              style={entrada}
              value={obs}
              onChange={(e) => setObs(e.target.value)}
              maxLength={200}
            />
          </label>
          <button
            type="submit"
            className="primary-btn"
            disabled={salvar.isPending}
            style={{ display: 'flex', alignItems: 'center', gap: 6, justifyContent: 'center' }}
          >
            <Plus size={16} />{' '}
            {salvar.isPending ? 'Salvando…' : editandoId ? 'Salvar alterações' : 'Registrar oferta'}
          </button>
          {editandoId && (
            <button
              type="button"
              className="glass-btn secondary"
              onClick={limparForm}
              style={{ display: 'flex', alignItems: 'center', gap: 6, justifyContent: 'center' }}
            >
              <X size={16} /> Cancelar edição
            </button>
          )}
        </form>
      )}

      <section className="intelligence-panel premium-card" style={{ marginBottom: 20 }}>
        <label style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 12 }}>
          <input
            type="checkbox"
            checked={soVigentes}
            onChange={(e) => setSoVigentes(e.target.checked)}
          />
          Mostrar só ofertas vigentes
        </label>
        {isLoading ? (
          <p>Carregando…</p>
        ) : lista.length === 0 ? (
          <p style={{ color: 'hsl(var(--text-muted))' }}>
            {soVigentes ? 'Nenhuma oferta vigente.' : 'Nenhuma oferta registrada.'}
          </p>
        ) : (
          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '0.9rem' }}>
              <thead>
                <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                  <th>Data</th>
                  <th>Comprador</th>
                  <th>Praça</th>
                  <th>Categoria</th>
                  <th style={{ textAlign: 'right' }}>Preço</th>
                  <th style={{ textAlign: 'right' }}>Prazo</th>
                  <th style={{ textAlign: 'right' }}>À vista equivalente</th>
                  <th style={{ textAlign: 'right' }}>Líquido na fazenda</th>
                  <th>Condições</th>
                  <th>Validade</th>
                  <th>Obs.</th>
                  {(podeCriar || podeExcluir || podeVender) && <th aria-label="Ações" />}
                </tr>
              </thead>
              <tbody>
                {lista.map((o: OfertaRow & { parceiro_id?: string | null }) => {
                  const frete = freteDaArroba(o.distancia_km, reaisKm, arrobasCarga);
                  const condicoes = [
                    rotuloPadrao(o.padrao),
                    o.livre_de_retencao === false ? 'com retenção' : '',
                    o.distancia_km ? `${String(o.distancia_km).replace('.', ',')} km` : '',
                    o.escala_dias ? `escala ${o.escala_dias} d` : '',
                    o.bonificacao
                      ? `${Number(o.bonificacao) > 0 ? 'bonificação' : 'desconto'} ${formatarCotacao(Math.abs(Number(o.bonificacao)))}`
                      : '',
                    o.contrato_id ? 'aceita' : '',
                  ].filter(Boolean);
                  const unidadeArroba = o.unidade === 'R$/@';
                  return (
                    <tr key={o.id} style={{ opacity: estaVigente(o, hoje) ? 1 : 0.55 }}>
                      <td>{dataBR(o.data_oferta)}</td>
                      <td>{o.comprador}</td>
                      <td>{o.praca ?? '—'}</td>
                      <td>{rotuloCategoria(o.categoria)}</td>
                      <td style={{ textAlign: 'right' }}>
                        {formatarCotacao(o.preco)} <small>{o.unidade.replace('R$', '')}</small>
                      </td>
                      <td style={{ textAlign: 'right' }}>
                        {o.prazo_dias === 0 ? 'à vista' : `${o.prazo_dias} d`}
                      </td>
                      <td style={{ textAlign: 'right' }}>
                        {formatarCotacao(valorAVista(o, taxaMes))}
                      </td>
                      <td style={{ textAlign: 'right' }}>
                        {unidadeArroba &&
                        (frete !== null ||
                          !!o.bonificacao ||
                          (o.livre_de_retencao === false && !!retencaoPct))
                          ? formatarCotacao(liquidoDe(o))
                          : '—'}
                        {unidadeArroba && o.livre_de_retencao === false && retencaoPct === null && (
                          <small> (sem descontar retenção: alíquota não informada)</small>
                        )}
                      </td>
                      <td>{condicoes.join(' · ') || '—'}</td>
                      <td>{o.validade ? dataBR(o.validade) : '—'}</td>
                      <td>{o.observacao ?? ''}</td>
                      {(podeCriar || podeExcluir || podeVender) && (
                        <td style={{ whiteSpace: 'nowrap' }}>
                          {podeCriar && (
                            <button
                              type="button"
                              aria-label={`Editar oferta de ${o.comprador}`}
                              title="Editar"
                              onClick={() => editar(o)}
                              style={{ background: 'none', border: 'none', cursor: 'pointer' }}
                            >
                              <Pencil size={16} />
                            </button>
                          )}
                          {podeVender && !o.contrato_id && o.categoria !== 'MILHO' && (
                            <button
                              type="button"
                              aria-label={`Fechar negócio com ${o.comprador}`}
                              title="Fechar negócio: abre o contrato de venda com estes dados"
                              onClick={() => fecharNegocio(o)}
                              style={{ background: 'none', border: 'none', cursor: 'pointer' }}
                            >
                              <FileSignature size={16} />
                            </button>
                          )}
                          {podeExcluir && (
                            <button
                              type="button"
                              aria-label={`Excluir oferta de ${o.comprador}`}
                              disabled={excluir.isPending}
                              onClick={async () => {
                                if (await confirmar(`Excluir a oferta de ${o.comprador}?`)) {
                                  excluir.mutate(o.id);
                                }
                              }}
                              style={{ background: 'none', border: 'none', cursor: 'pointer' }}
                            >
                              <Trash2 size={16} />
                            </button>
                          )}
                        </td>
                      )}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="intelligence-panel premium-card" style={{ marginBottom: 20 }}>
        <h3 style={{ margin: '0 0 4px' }}>Quanto cada comprador pagou contra o indicador</h3>
        <p style={{ margin: '0 0 12px', fontSize: '0.85rem', color: 'hsl(var(--text-muted))' }}>
          Boi gordo nos últimos 90 dias: média da diferença entre o valor à vista da oferta e o
          indicador de São Paulo do dia em que ela foi feita.
        </p>
        {historico.length === 0 ? (
          <p style={{ color: 'hsl(var(--text-muted))' }}>
            Sem ofertas de boi gordo nos últimos 90 dias.
          </p>
        ) : (
          <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '0.9rem' }}>
            <thead>
              <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                <th>Comprador</th>
                <th style={{ textAlign: 'right' }}>Ofertas</th>
                <th style={{ textAlign: 'right' }}>Diferença média por @</th>
              </tr>
            </thead>
            <tbody>
              {historico.map((h) => (
                <tr key={h.chave}>
                  <td>{h.comprador}</td>
                  <td style={{ textAlign: 'right' }}>{h.ofertas}</td>
                  <td
                    style={{
                      textAlign: 'right',
                      color: h.diferencial >= 0 ? '#16a34a' : '#dc2626',
                      fontWeight: 600,
                    }}
                  >
                    {h.diferencial >= 0 ? '+' : '−'}
                    {formatarCotacao(Math.abs(h.diferencial))}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>

      <FonteRodape data={precoPraca?.indicador_data} />
    </div>
  );
};
