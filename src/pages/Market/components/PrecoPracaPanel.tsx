import React, { useState } from 'react';
import { SugestoesDeMunicipio } from '../../../components/Forms/SugestoesDeMunicipio';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { MapPin } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { usePermissions } from '../../../hooks/usePermissions';
import { usePrecoPraca } from '../../../hooks/useMercado';
import { dataBR, formatarCotacao, lerNumeroBR } from '../../../lib/marketIndicators';
import { AVISO_SEM_BASE, comSinal, descreverPrecoPraca } from '../../../lib/precoPraca';
import './RelacaoTrocaPanel.css';

const UFS =
  'AC AL AM AP BA CE DF ES GO MA MG MS MT PA PB PE PI PR RJ RN RO RR RS SC SE SP TO'.split(' ');

/**
 * Preço do boi gordo na praça da fazenda (MER-02): o que vale na margem, nas ofertas e na calculadora.
 * A base é quanto a praça paga a mais ou a menos que o indicador de São Paulo.
 */
export const PrecoPracaPanel: React.FC = () => {
  const { can } = usePermissions();
  const { data: preco, isError } = usePrecoPraca();
  const [editando, setEditando] = useState(false);

  if (isError || !preco) {
    return null;
  }
  const praca = [preco.praca_nome, preco.praca_uf].filter(Boolean).join(' / ');
  const doIndicador =
    preco.origem === 'INDICADOR_COM_BASE' || preco.origem === 'INDICADOR_SP_SEM_BASE';

  return (
    <section className="intelligence-panel premium-card rtp">
      <div className="rtp-head">
        <div className="title-info">
          <MapPin size={20} className="text-brand" />
          <div>
            <h3>Preço da sua praça</h3>
            <p>
              Boi gordo, R$ por arroba de carcaça à vista
              {preco.fazenda_nome ? ` · ${preco.fazenda_nome}` : ''}
              {praca ? ` · ${praca}` : ''}
            </p>
          </div>
        </div>
        {preco.fazenda_id && can('mercado', 'write') && !editando && (
          <button type="button" className="glass-btn secondary" onClick={() => setEditando(true)}>
            {preco.base === null ? 'Informar praça e base' : 'Alterar praça e base'}
          </button>
        )}
      </div>

      <div className="rtp-grid">
        <div className="rtp-card">
          <div className="rtp-nome">Preço usado nas contas</div>
          <div className="rtp-valor">{formatarCotacao(preco.valor)}</div>
          <div className="rtp-linha">{descreverPrecoPraca(preco)}</div>
          {!doIndicador && preco.indicador_valor !== null && (
            <div className="rtp-fonte">
              Indicador de São Paulo: {formatarCotacao(preco.indicador_valor)} em{' '}
              {dataBR(preco.indicador_data)}
            </div>
          )}
          {preco.origem === 'INDICADOR_SP_SEM_BASE' && (
            <div className="rtp-leitura" style={{ color: '#b45309' }}>
              {preco.fazenda_id
                ? AVISO_SEM_BASE
                : 'Escolha uma fazenda no topo da tela para usar o preço da praça dela.'}
            </div>
          )}
        </div>
        {editando && preco.fazenda_id && (
          <FormPraca
            key={preco.fazenda_id}
            fazendaId={preco.fazenda_id}
            inicial={{
              nome: preco.praca_nome ?? '',
              uf: preco.praca_uf ?? '',
              base: preco.base === null ? '' : String(preco.base).replace('.', ','),
            }}
            onFechar={() => setEditando(false)}
          />
        )}
      </div>
    </section>
  );
};

const FormPraca: React.FC<{
  fazendaId: string;
  inicial: { nome: string; uf: string; base: string };
  onFechar: () => void;
}> = ({ fazendaId, inicial, onFechar }) => {
  const qc = useQueryClient();
  const [nome, setNome] = useState(inicial.nome);
  const [uf, setUf] = useState(inicial.uf);
  const [base, setBase] = useState(inicial.base);

  const { data: sugestao } = useQuery({
    queryKey: ['market', 'base_sugerida', fazendaId],
    staleTime: 10 * 60 * 1000,
    queryFn: async (): Promise<{ base: number | null; vendas: number } | null> => {
      const { data, error } = await supabase.rpc('mercado_base_sugerida', {
        p_fazenda_id: fazendaId,
      });
      return error ? null : data;
    },
  });
  const baseSugerida = sugestao?.base ?? null;

  const salvar = useMutation({
    mutationFn: async () => {
      const txt = base.trim().replace('−', '-').replace(/^\+/, '');
      const n =
        txt === '' ? null : txt.startsWith('-') ? -lerNumeroBR(txt.slice(1)) : lerNumeroBR(txt);
      if (n !== null && !Number.isFinite(n)) {
        throw new Error('Base inválida. Exemplo: -18,00');
      }
      const { error } = await supabase.rpc('mercado_salvar_praca', {
        p_fazenda_id: fazendaId,
        p_praca_uf: uf || null,
        p_praca_nome: nome.trim() || null,
        p_base: n,
      });
      if (error) {
        throw new Error(error.message);
      }
    },
    onSuccess: () => {
      toast.success('Praça salva.');
      qc.invalidateQueries({ queryKey: ['market'] });
      onFechar();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <form
      className="rtp-card"
      onSubmit={(e) => {
        e.preventDefault();
        salvar.mutate();
      }}
    >
      <div className="mkt-campos">
        <label>
          Cidade ou região
          <input
            value={nome}
            maxLength={120}
            placeholder="Ex.: Cáceres"
            onChange={(e) => setNome(e.target.value)}
            list="municipios-da-praca"
          />
          <SugestoesDeMunicipio id="municipios-da-praca" termo={nome} uf={uf} soNome />
        </label>
        <label style={{ maxWidth: 90 }}>
          Estado
          <select value={uf} onChange={(e) => setUf(e.target.value)}>
            <option value="">—</option>
            {UFS.map((u) => (
              <option key={u}>{u}</option>
            ))}
          </select>
        </label>
        <label style={{ maxWidth: 150 }}>
          Base (R$/@)
          <input value={base} placeholder="Ex.: -18,00" onChange={(e) => setBase(e.target.value)} />
        </label>
      </div>
      <div className="rtp-fonte" style={{ marginTop: 8 }}>
        Base é quanto a sua praça paga a mais (+) ou a menos (−) que o indicador de São Paulo.
        {baseSugerida !== null && (
          <>
            {' '}
            Nas suas vendas de machos dos últimos 12 meses ({sugestao?.vendas}), a diferença média
            foi de {comSinal(Number(baseSugerida))}.{' '}
            <button
              type="button"
              className="mkt-link"
              onClick={() => setBase(String(baseSugerida).replace('.', ','))}
            >
              Usar esse valor
            </button>
          </>
        )}
      </div>
      <div className="mkt-acoes">
        <button type="submit" className="glass-btn primary" disabled={salvar.isPending}>
          {salvar.isPending ? 'Salvando…' : 'Salvar'}
        </button>
        <button type="button" className="glass-btn secondary" onClick={onFechar}>
          Cancelar
        </button>
      </div>
    </form>
  );
};
