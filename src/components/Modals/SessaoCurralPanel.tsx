import { lerTudo } from '../../utils/supabasePaging';
import { concordar } from '../../lib/concordar';
import React, { useEffect, useState } from 'react';
import { ChevronDown, ChevronUp, Plus, Trash2 } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { TIPOS_MANEJO_FORM } from '../../constants/sanidade';
import {
  MAX_FAIXAS_APARTACAO,
  faixasSobrepostas,
  type FaixaApartacao,
  type SanitarioSessao,
} from '../../utils/curral';
import { CampoNumero } from '../Form/CampoNumero';

/** Métodos aceitos por rpc_registrar_castracao (mesmos do modal de castração). */
const METODOS_CASTRACAO = [
  { id: 'CIRURGICA', label: 'Cirúrgica' },
  { id: 'BURDIZZO', label: 'Burdizzo' },
  { id: 'ELASTRADOR', label: 'Elastrador' },
  { id: 'IMUNOCASTRACAO', label: 'Imunocastração' },
] as const;

interface Props {
  tenantId: string;
  lotes: { id: string; nome: string }[];
  faixas: FaixaApartacao[];
  onFaixas: (f: FaixaApartacao[]) => void;
  sanitario: SanitarioSessao;
  onSanitario: (s: SanitarioSessao) => void;
  metodoCastracao: string;
  onMetodoCastracao: (m: string) => void;
  loteDesmamaId: string;
  onLoteDesmama: (id: string) => void;
  totalCastrar: number;
  totalDesmamar: number;
  disabled?: boolean;
}

const rotulo: React.CSSProperties = {
  display: 'block',
  fontSize: '10px',
  fontWeight: 800,
  color: 'hsl(var(--text-muted))',
  marginBottom: '4px',
};
const campo: React.CSSProperties = {
  width: '100%',
  padding: '7px 10px',
  background: 'hsl(var(--bg-card))',
  border: '1px solid hsl(var(--border))',
  borderRadius: '8px',
  color: 'hsl(var(--text-main))',
  fontSize: '12px',
  fontWeight: 600,
};
const bloco: React.CSSProperties = {
  background: 'hsl(var(--bg-card))',
  border: '1px solid hsl(var(--border) / 0.6)',
  borderRadius: '10px',
  padding: '12px',
};

/**
 * Painel "Nesta passada" (REB-35): regras de apartação por faixa de peso, manejo sanitário único para
 * todos os animais pesados e as opções de castração/desmama marcadas nas linhas. Só guarda o que o
 * usuário escolheu; quem grava é `lib/sessaoCurral`.
 */
export const SessaoCurralPanel: React.FC<Props> = ({
  tenantId,
  lotes,
  faixas,
  onFaixas,
  sanitario,
  onSanitario,
  metodoCastracao,
  onMetodoCastracao,
  loteDesmamaId,
  onLoteDesmama,
  totalCastrar,
  totalDesmamar,
  disabled,
}) => {
  const [aberto, setAberto] = useState(false);
  const [produtos, setProdutos] = useState<
    { id: string; nome: string; unidade: string | null; custo_medio: number | null }[]
  >([]);

  useEffect(() => {
    if (!aberto || !sanitario.ativo || produtos.length > 0 || !tenantId) {
      return;
    }
    let vivo = true;
    lerTudo<any>(
      supabase
        .from('produtos')
        .select('id, nome, unidade, custo_medio')
        .eq('tenant_id', tenantId)
        .eq('is_storable', true)
        .is('deleted_at', null)
        .order('nome')
        .order('id')
    ).then(({ data }) => {
      if (vivo && data) {
        setProdutos(data as typeof produtos);
      }
    });
    return () => {
      vivo = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [aberto, sanitario.ativo, tenantId]);

  const sobrepostas = faixasSobrepostas(faixas);
  const alterarFaixa = (i: number, patch: Partial<FaixaApartacao>) =>
    onFaixas(faixas.map((f, k) => (k === i ? { ...f, ...patch } : f)));
  const resumoFechado = [
    faixas.length > 0 ? concordar(`${faixas.length} faixa(s) de apartação`) : null,
    sanitario.ativo ? `manejo: ${sanitario.titulo || '(sem título)'}` : null,
    totalCastrar > 0 ? `${totalCastrar} a castrar` : null,
    totalDesmamar > 0 ? `${totalDesmamar} a desmamar` : null,
  ].filter(Boolean);

  return (
    <div
      data-testid="sessao-curral"
      style={{
        padding: '10px 20px',
        background: 'hsl(var(--brand) / 0.03)',
        borderBottom: '1px solid hsl(var(--border) / 0.4)',
      }}
    >
      <button
        type="button"
        onClick={() => setAberto((v) => !v)}
        aria-expanded={aberto}
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: '8px',
          background: 'none',
          border: 'none',
          cursor: 'pointer',
          fontSize: '12px',
          fontWeight: 900,
          color: 'hsl(var(--text-main))',
          padding: 0,
          width: '100%',
        }}
      >
        {aberto ? <ChevronUp size={14} /> : <ChevronDown size={14} />}
        Nesta passada
        <span style={{ fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
          {resumoFechado.length > 0
            ? `— ${resumoFechado.join(' · ')}`
            : '— apartar por peso, aplicar manejo, castrar, desmamar'}
        </span>
      </button>

      {aberto && (
        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(300px, 1fr))',
            gap: '12px',
            marginTop: '10px',
          }}
        >
          {/* (a) Apartação */}
          <div style={bloco}>
            <div style={{ ...rotulo, fontSize: '11px', color: 'hsl(var(--text-main))' }}>
              Apartação por faixa de peso
            </div>
            <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginBottom: '8px' }}>
              Peso mínimo (inclusive) e máximo (exclusivo). Cada linha pesada ganha o lote sugerido
              e você pode trocar.
            </div>
            {faixas.map((f, i) => (
              <div
                key={i}
                style={{
                  display: 'grid',
                  gridTemplateColumns: '70px 70px 1fr 28px',
                  gap: '6px',
                  marginBottom: '6px',
                  alignItems: 'end',
                }}
              >
                <div>
                  {i === 0 && <label style={rotulo}>De (kg)</label>}
                  <input
                    aria-label={`Faixa ${i + 1}: peso mínimo`}
                    style={campo}
                    inputMode="decimal"
                    placeholder="—"
                    value={f.min}
                    disabled={disabled}
                    onChange={(e) => alterarFaixa(i, { min: e.target.value })}
                  />
                </div>
                <div>
                  {i === 0 && <label style={rotulo}>Até (kg)</label>}
                  <input
                    aria-label={`Faixa ${i + 1}: peso máximo`}
                    style={campo}
                    inputMode="decimal"
                    placeholder="—"
                    value={f.max}
                    disabled={disabled}
                    onChange={(e) => alterarFaixa(i, { max: e.target.value })}
                  />
                </div>
                <div>
                  {i === 0 && <label style={rotulo}>Lote de destino</label>}
                  <select
                    aria-label={`Faixa ${i + 1}: lote de destino`}
                    style={campo}
                    value={f.loteId}
                    disabled={disabled}
                    onChange={(e) => alterarFaixa(i, { loteId: e.target.value })}
                  >
                    <option value="">Escolha o lote</option>
                    {lotes.map((l) => (
                      <option key={l.id} value={l.id}>
                        {l.nome}
                      </option>
                    ))}
                  </select>
                </div>
                <button
                  type="button"
                  aria-label={`Remover faixa ${i + 1}`}
                  disabled={disabled}
                  onClick={() => onFaixas(faixas.filter((_, k) => k !== i))}
                  style={{
                    background: 'none',
                    border: 'none',
                    cursor: 'pointer',
                    color: 'hsl(var(--text-muted))',
                    padding: '6px 0',
                  }}
                >
                  <Trash2 size={14} />
                </button>
              </div>
            ))}
            {faixas.length < MAX_FAIXAS_APARTACAO && (
              <button
                type="button"
                disabled={disabled}
                onClick={() => onFaixas([...faixas, { min: '', max: '', loteId: '' }])}
                className="glass-btn secondary"
                style={{
                  padding: '6px 10px',
                  borderRadius: '8px',
                  fontSize: '11px',
                  fontWeight: 800,
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: '4px',
                }}
              >
                <Plus size={12} /> Adicionar faixa
              </button>
            )}
            {sobrepostas.length > 0 && (
              <div role="alert" style={{ fontSize: '11px', color: '#b45309', marginTop: '6px' }}>
                As faixas {sobrepostas.map(([a, b]) => `${a + 1} e ${b + 1}`).join('; ')} se
                sobrepõem: vale a primeira.
              </div>
            )}
          </div>

          {/* (b) Manejo sanitário */}
          <div style={bloco}>
            <label
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                fontSize: '11px',
                fontWeight: 900,
                color: 'hsl(var(--text-main))',
                marginBottom: '8px',
              }}
            >
              <input
                type="checkbox"
                checked={sanitario.ativo}
                disabled={disabled}
                onChange={(e) => onSanitario({ ...sanitario, ativo: e.target.checked })}
              />
              Manejo sanitário para todos os pesados
            </label>
            {sanitario.ativo && (
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}>
                <div>
                  <label style={rotulo}>Tipo</label>
                  <select
                    style={campo}
                    value={sanitario.tipo}
                    disabled={disabled}
                    onChange={(e) => onSanitario({ ...sanitario, tipo: e.target.value })}
                  >
                    {TIPOS_MANEJO_FORM.filter((t) => t.value !== 'cirurgia').map((t) => (
                      <option key={t.value} value={t.value}>
                        {t.label}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label style={rotulo}>Título</label>
                  <input
                    style={campo}
                    placeholder="Ex: Vermifugação"
                    value={sanitario.titulo}
                    disabled={disabled}
                    onChange={(e) => onSanitario({ ...sanitario, titulo: e.target.value })}
                  />
                </div>
                <div style={{ gridColumn: 'span 2' }}>
                  <label style={rotulo}>Produto do estoque</label>
                  <select
                    style={campo}
                    value={sanitario.produto_id}
                    disabled={disabled}
                    onChange={(e) => {
                      const p = produtos.find((x) => x.id === e.target.value);
                      onSanitario({
                        ...sanitario,
                        produto_id: p?.id ?? '',
                        produto: p?.nome ?? '',
                      });
                    }}
                  >
                    <option value="">Selecione o produto…</option>
                    {produtos.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.nome} ({p.unidade || 'UN'})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label style={rotulo}>Dose por animal</label>
                  <input
                    style={campo}
                    placeholder="Ex: 5 ml"
                    value={sanitario.dose}
                    disabled={disabled}
                    onChange={(e) => onSanitario({ ...sanitario, dose: e.target.value })}
                  />
                </div>
                <div>
                  <label style={rotulo}>Via</label>
                  <select
                    style={campo}
                    value={sanitario.via_aplicacao}
                    disabled={disabled}
                    onChange={(e) => onSanitario({ ...sanitario, via_aplicacao: e.target.value })}
                  >
                    <option value="IM">Intramuscular (IM)</option>
                    <option value="SC">Subcutânea (SC)</option>
                    <option value="ORAL">Oral</option>
                    <option value="TOPICO">Tópico</option>
                    <option value="IV">Intravenosa (IV)</option>
                  </select>
                </div>
                <div>
                  <label style={rotulo}>Carência (dias)</label>
                  <CampoNumero
                    casas={0}
                    className=""
                    style={campo}
                    min={0}
                    value={sanitario.carencia_dias}
                    disabled={disabled}
                    onChange={(e) => onSanitario({ ...sanitario, carencia_dias: e.target.value })}
                  />
                </div>
                <div>
                  <label style={rotulo}>Lote do frasco</label>
                  <input
                    style={campo}
                    maxLength={60}
                    value={sanitario.lote_produto}
                    disabled={disabled}
                    onChange={(e) => onSanitario({ ...sanitario, lote_produto: e.target.value })}
                  />
                </div>
                <div style={{ gridColumn: 'span 2' }}>
                  <label style={rotulo}>Validade do frasco</label>
                  <input
                    style={campo}
                    type="date"
                    value={sanitario.validade_produto}
                    disabled={disabled}
                    onChange={(e) =>
                      onSanitario({ ...sanitario, validade_produto: e.target.value })
                    }
                  />
                </div>
              </div>
            )}
          </div>

          {/* (c) Castração e desmama */}
          <div style={bloco}>
            <div style={{ ...rotulo, fontSize: '11px', color: 'hsl(var(--text-main))' }}>
              Castração e desmama (marque nas linhas)
            </div>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}>
              <div>
                <label style={rotulo}>Método de castração ({totalCastrar})</label>
                <select
                  style={campo}
                  value={metodoCastracao}
                  disabled={disabled}
                  onChange={(e) => onMetodoCastracao(e.target.value)}
                >
                  {METODOS_CASTRACAO.map((m) => (
                    <option key={m.id} value={m.id}>
                      {m.label}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label style={rotulo}>Lote de desmama ({totalDesmamar})</label>
                <select
                  style={campo}
                  value={loteDesmamaId}
                  disabled={disabled}
                  onChange={(e) => onLoteDesmama(e.target.value)}
                >
                  <option value="">Manter no lote atual</option>
                  {lotes.map((l) => (
                    <option key={l.id} value={l.id}>
                      {l.nome}
                    </option>
                  ))}
                </select>
              </div>
            </div>
            <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}>
              Desmamar grava a data, a pesagem tipo Desmama e, se escolhido, move para o lote de
              desmama. A castração vale só para machos inteiros.
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
