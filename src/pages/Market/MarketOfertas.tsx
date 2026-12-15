import React, { useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Plus, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { usePrecoPraca } from '../../hooks/useMercado';
import { FonteRodape } from './components/FonteRodape';
import {
  AVISO_SEM_BASE,
  descreverPrecoPraca,
  referenciaDaPraca,
  valorAVista,
} from '../../lib/precoPraca';
import { dataBR, formatarCotacao, hojeISO, lerNumeroBR } from '../../lib/marketIndicators';

interface OfertaRow {
  id: string;
  comprador: string;
  praca: string | null;
  categoria: string;
  preco: number;
  unidade: string;
  prazo_dias: number;
  data_oferta: string;
  validade: string | null;
  observacao: string | null;
}

const CATEGORIAS: { id: string; rotulo: string; unidade: string }[] = [
  { id: 'BOI_GORDO', rotulo: 'Boi gordo', unidade: 'R$/@' },
  { id: 'VACA_GORDA', rotulo: 'Vaca gorda', unidade: 'R$/@' },
  { id: 'NOVILHA', rotulo: 'Novilha', unidade: 'R$/@' },
  { id: 'BEZERRO', rotulo: 'Bezerro', unidade: 'R$/cab.' },
  { id: 'MILHO', rotulo: 'Milho', unidade: 'R$/saca' },
];

const rotuloCategoria = (id: string) => CATEGORIAS.find((c) => c.id === id)?.rotulo ?? id;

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

export const MarketOfertas: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const podeCriar = can('mercado', 'write');
  const podeExcluir = can('mercado', 'delete');
  const { data: precoPraca } = usePrecoPraca();
  const taxaMes = Number(precoPraca?.taxa_mensal_pct ?? 1);

  const [comprador, setComprador] = useState('');
  const [praca, setPraca] = useState('');
  const [categoria, setCategoria] = useState('BOI_GORDO');
  const [precoTxt, setPrecoTxt] = useState('');
  const [prazo, setPrazo] = useState('0');
  const [dataOferta, setDataOferta] = useState(hojeISO());
  const [validade, setValidade] = useState('');
  const [obs, setObs] = useState('');
  const [soVigentes, setSoVigentes] = useState(true);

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
      return (data ?? []).map((o: any) => ({ ...o, preco: Number(o.preco) })) as OfertaRow[];
    },
  });

  const criar = useMutation({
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
      const { error } = await supabase.from('market_ofertas').insert({
        tenant_id: activeTenantId!,
        comprador: comprador.trim(),
        praca: praca.trim() || null,
        categoria,
        preco,
        unidade: CATEGORIAS.find((c) => c.id === categoria)?.unidade ?? 'R$/@',
        prazo_dias: prazoNum,
        data_oferta: dataOferta,
        validade: validade || null,
        observacao: obs.trim() || null,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Oferta registrada.');
      setComprador('');
      setPraca('');
      setPrecoTxt('');
      setPrazo('0');
      setValidade('');
      setObs('');
      qc.invalidateQueries({ queryKey: ['market_ofertas'] });
      qc.invalidateQueries({ queryKey: ['market'] }); // a oferta entra no preço da praça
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

  // Melhor oferta vigente de boi gordo, em R$/@ como o indicador.
  const melhor = useMemo(
    () =>
      ofertas
        .filter((o) => o.categoria === 'BOI_GORDO' && estaVigente(o, hoje))
        .sort((a, b) => valorAVista(b, taxaMes) - valorAVista(a, taxaMes))[0],
    [ofertas, hoje, taxaMes]
  );
  const referencia = referenciaDaPraca(precoPraca);
  const temBase = precoPraca?.base !== null && precoPraca?.base !== undefined;
  const nomeReferencia = temBase ? 'indicador ajustado à sua praça' : 'indicador de São Paulo';
  const melhorAVista = melhor ? valorAVista(melhor, taxaMes) : null;
  const spread = melhorAVista !== null && referencia !== null ? melhorAVista - referencia : null;

  return (
    <div style={{ padding: 24, display: 'flex', flexDirection: 'column', gap: 20 }}>
      <header>
        <h1 style={{ margin: 0 }}>Ofertas por praça e frigorífico</h1>
        <p style={{ margin: '4px 0 0', color: 'hsl(var(--text-muted))' }}>
          Preços que compradores da sua região estão pagando, lançados pela equipe. Servem para
          comparar com o indicador e entram no preço da sua praça.
        </p>
      </header>

      <section
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))',
          gap: 12,
        }}
      >
        <div className="glass-card" style={{ padding: 16 }}>
          <div style={{ fontSize: '0.8rem', color: 'hsl(var(--text-muted))' }}>
            Melhor oferta vigente (boi gordo, a valor à vista)
          </div>
          <div style={{ fontSize: '1.6rem', fontWeight: 700 }}>
            {melhorAVista !== null ? formatarCotacao(melhorAVista) : '---'}
          </div>
          <div style={{ fontSize: '0.8rem' }}>
            {melhor
              ? `${melhor.comprador}${melhor.praca ? ` · ${melhor.praca}` : ''}${melhor.prazo_dias > 0 ? ` · ${melhor.prazo_dias} d, a valor à vista` : ''}`
              : 'Nenhuma oferta vigente'}
          </div>
        </div>
        <div className="glass-card" style={{ padding: 16 }}>
          <div style={{ fontSize: '0.8rem', color: 'hsl(var(--text-muted))' }}>
            Preço da sua praça (boi gordo)
          </div>
          <div style={{ fontSize: '1.6rem', fontWeight: 700 }}>
            {formatarCotacao(precoPraca?.valor)}
          </div>
          <div style={{ fontSize: '0.8rem' }}>{descreverPrecoPraca(precoPraca)}</div>
        </div>
        <div className="glass-card" style={{ padding: 16 }}>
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
        <p role="status" style={{ margin: 0, fontSize: '0.85rem', color: '#b45309' }}>
          {precoPraca.fazenda_id
            ? `${AVISO_SEM_BASE} Informe a base em Intelligence Hub › Preço da sua praça.`
            : 'Escolha uma fazenda para comparar com o preço da praça dela.'}
        </p>
      )}

      {podeCriar && (
        <form
          className="glass-card"
          style={{
            padding: 16,
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(170px, 1fr))',
            gap: 12,
            alignItems: 'end',
          }}
          onSubmit={(e) => {
            e.preventDefault();
            criar.mutate();
          }}
        >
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
            Preço
            <input
              style={entrada}
              inputMode="decimal"
              placeholder="Ex.: 312,50"
              value={precoTxt}
              onChange={(e) => setPrecoTxt(e.target.value)}
            />
          </label>
          <label style={campo}>
            Prazo (dias)
            <input
              style={entrada}
              type="number"
              min={0}
              max={365}
              value={prazo}
              onChange={(e) => setPrazo(e.target.value)}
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
            className="btn-primary"
            disabled={criar.isPending}
            style={{ display: 'flex', alignItems: 'center', gap: 6, justifyContent: 'center' }}
          >
            <Plus size={16} /> {criar.isPending ? 'Salvando…' : 'Registrar oferta'}
          </button>
        </form>
      )}

      <section className="glass-card" style={{ padding: 16 }}>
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
                  <th>Validade</th>
                  <th>Obs.</th>
                  {podeExcluir && <th aria-label="Ações" />}
                </tr>
              </thead>
              <tbody>
                {lista.map((o) => (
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
                    <td>{o.validade ? dataBR(o.validade) : '—'}</td>
                    <td>{o.observacao ?? ''}</td>
                    {podeExcluir && (
                      <td>
                        <button
                          type="button"
                          aria-label={`Excluir oferta de ${o.comprador}`}
                          disabled={excluir.isPending}
                          onClick={() => {
                            if (window.confirm(`Excluir a oferta de ${o.comprador}?`)) {
                              excluir.mutate(o.id);
                            }
                          }}
                          style={{ background: 'none', border: 'none', cursor: 'pointer' }}
                        >
                          <Trash2 size={16} />
                        </button>
                      </td>
                    )}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <FonteRodape data={precoPraca?.indicador_data} />
    </div>
  );
};
