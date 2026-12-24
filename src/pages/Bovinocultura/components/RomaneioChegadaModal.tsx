import { concordar } from '../../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import ReactDOM from 'react-dom';
import { useQuery } from '@tanstack/react-query';
import { CheckCircle2 } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { TIPO_DESTINO_LABEL, normalizarComposicao, quebraPesoPct } from '../../../utils/romaneio';
import { numeroBr } from '../../../utils/numeroDigitado';
import { CampoNumero } from '../../../components/Form/CampoNumero';

export interface DadosChegada {
  data_chegada: string;
  peso_chegada_kg: number | null;
  animais_mortos: string[];
  observacao: string | null;
  /** Prazo do recebimento em dias (venda/abate). */
  prazo_dias?: number;
}

interface RomaneioChegadaModalProps {
  romaneio: any;
  saving?: boolean;
  onClose: () => void;
  onConfirm: (dados: DadosChegada) => void;
}

const STATUS_FINAL: Record<string, string> = {
  ABATE: 'ABATIDO',
  VENDA: 'VENDIDO',
  TRANSFERENCIA: 'TRANSFERIDO',
};

const hojeISO = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const fmtKg = (n: number) => `${n.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`;

/** Confirma a chegada: data, peso na chegada (quebra) e animais mortos no transporte. */
export const RomaneioChegadaModal: React.FC<RomaneioChegadaModalProps> = ({
  romaneio,
  saving = false,
  onClose,
  onConfirm,
}) => {
  const [data, setData] = useState(hojeISO());
  const [peso, setPeso] = useState('');
  const [obs, setObs] = useState('');
  const [prazo, setPrazo] = useState('30');
  const [mortos, setMortos] = useState<Set<string>>(new Set());

  const { data: animais = [], isLoading } = useQuery({
    queryKey: ['romaneio_animais', romaneio.id],
    staleTime: 60 * 1000,
    queryFn: async () => {
      const { data: rows, error } = await supabase
        .from('romaneios_animais')
        .select('animal_id, animais(brinco, peso_atual)')
        .eq('romaneio_id', romaneio.id);
      if (error) {
        throw error;
      }
      return (rows || [])
        .map((r: any) => ({
          id: r.animal_id as string,
          brinco: (r.animais?.brinco as string) || r.animal_id,
          peso: Number(r.animais?.peso_atual || 0),
        }))
        .sort((a, b) => a.brinco.localeCompare(b.brinco, 'pt-BR', { numeric: true }));
    },
  });

  useEffect(() => {
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !saving) {
        onClose();
      }
    };
    document.addEventListener('keydown', aoTeclar);
    return () => document.removeEventListener('keydown', aoTeclar);
  }, [saving, onClose]);

  const pesoEmbarque = useMemo(
    () => normalizarComposicao(romaneio.composicao_carga).reduce((s, i) => s + i.peso_total, 0),
    [romaneio.composicao_carga]
  );
  const pesoNum = peso.trim() === '' ? null : numeroBr(peso);
  const pesoValido = pesoNum === null || (Number.isFinite(pesoNum) && pesoNum > 0);
  const quebra = pesoNum && pesoNum > 0 ? quebraPesoPct(pesoEmbarque, pesoNum) : null;
  // ROM-15: o alerta acompanha a quebra configurada na fazenda (margem de 1 ponto), não um 4% fixo.
  const { quebraEmbarquePct } = useParametrosPecuaria();
  const limiteQuebra = quebraEmbarquePct + 1;

  const dataEmbarque = String(romaneio.data || '').slice(0, 10);
  const dataValida = !!data && data <= hojeISO() && (!dataEmbarque || data >= dataEmbarque);
  const valido = dataValida && pesoValido && obs.length <= 300;

  // Transferência para fazenda do grupo: o animal continua no rebanho, agora na fazenda de destino.
  const statusFinal =
    romaneio.tipo_destino === 'TRANSFERENCIA' && romaneio.fazenda_destino_id
      ? 'ATIVO na fazenda de destino'
      : STATUS_FINAL[romaneio.tipo_destino] || 'concluído';
  const vivos = Math.max((animais.length || Number(romaneio.animais_qtd) || 0) - mortos.size, 0);

  const alternar = (id: string) =>
    setMortos((prev) => {
      const novo = new Set(prev);
      if (novo.has(id)) {
        novo.delete(id);
      } else {
        novo.add(id);
      }
      return novo;
    });

  const rotulo: React.CSSProperties = {
    fontSize: '12px',
    fontWeight: 700,
    color: 'hsl(var(--text-main))',
  };
  const ajuda: React.CSSProperties = { fontSize: '11px', color: 'hsl(var(--text-muted))' };

  return ReactDOM.createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="romaneio-chegada-title"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 10000,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        background: 'hsl(0 0% 0% / 0.5)',
        padding: '16px',
      }}
      onMouseDown={(e) => {
        if (e.target === e.currentTarget && !saving) {
          onClose();
        }
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: '520px',
          maxHeight: '92vh',
          overflowY: 'auto',
          background: 'hsl(var(--bg-card, var(--bg-main)))',
          border: '1px solid hsl(var(--border))',
          borderRadius: '18px',
          padding: '22px',
          display: 'flex',
          flexDirection: 'column',
          gap: '14px',
          boxShadow: '0 20px 50px hsl(0 0% 0% / 0.35)',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
          <CheckCircle2 size={20} style={{ color: 'hsl(142 71% 45%)' }} />
          <h3
            id="romaneio-chegada-title"
            style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: 'hsl(var(--text-main))' }}
          >
            Confirmar chegada — {romaneio.codigo || romaneio.id}
          </h3>
        </div>

        <p style={{ margin: 0, ...ajuda, fontSize: '13px', lineHeight: 1.5 }}>
          Destino:{' '}
          <strong>{TIPO_DESTINO_LABEL[romaneio.tipo_destino] || romaneio.tipo_destino}</strong>. Os
          animais que chegaram vivos serão marcados como <strong>{statusFinal}</strong>. Se errar,
          use “Estornar conclusão” na lista de romaneios.
        </p>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
          <label htmlFor="chegada-data" style={rotulo}>
            Data da chegada
          </label>
          <input
            id="chegada-data"
            type="date"
            className="tauze-input"
            value={data}
            min={dataEmbarque || undefined}
            max={hojeISO()}
            onChange={(e) => setData(e.target.value)}
          />
          {!dataValida && (
            <span style={{ ...ajuda, color: 'hsl(348 83% 47%)' }}>
              A chegada não pode ser futura nem anterior ao embarque.
            </span>
          )}
        </div>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
          <label htmlFor="chegada-peso" style={rotulo}>
            Peso total na chegada (kg) <span style={{ fontWeight: 500 }}>(opcional)</span>
          </label>
          <CampoNumero
            id="chegada-peso"
            min="0"
            className="tauze-input"
            value={peso}
            onChange={(e) => setPeso(e.target.value)}
            placeholder={pesoEmbarque > 0 ? `Embarcado: ${fmtKg(pesoEmbarque)}` : 'Ex.: 9700'}
          />
          {quebra !== null && (
            <span
              style={{ ...ajuda, color: quebra > limiteQuebra ? 'hsl(38 92% 40%)' : undefined }}
            >
              {quebra >= 0 ? 'Quebra de peso' : 'Ganho de peso'}:{' '}
              {Math.abs(quebra).toFixed(1).replace('.', ',')}%
              {pesoNum ? ` (${fmtKg(pesoEmbarque)} → ${fmtKg(pesoNum)})` : ''}
              {quebra > limiteQuebra ? ' — acima do usual no transporte' : ''}
            </span>
          )}
          {!pesoValido && (
            <span style={{ ...ajuda, color: 'hsl(348 83% 47%)' }}>
              Informe um peso maior que zero.
            </span>
          )}
        </div>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
          <span style={rotulo}>
            Animais mortos no transporte{' '}
            <span style={{ fontWeight: 500 }}>(marque, se houver)</span>
          </span>
          <div
            style={{
              maxHeight: '180px',
              overflowY: 'auto',
              border: '1px solid hsl(var(--border))',
              borderRadius: '12px',
              padding: '6px 10px',
              display: 'flex',
              flexDirection: 'column',
              gap: '2px',
            }}
          >
            {isLoading && <span style={ajuda}>Carregando animais…</span>}
            {!isLoading && animais.length === 0 && (
              <span style={ajuda}>
                Lista de animais indisponível para este romaneio (embarque antigo). Os animais serão
                concluídos como {statusFinal}.
              </span>
            )}
            {animais.map((a) => (
              <label
                key={a.id}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  fontSize: '13px',
                  cursor: 'pointer',
                }}
              >
                <input type="checkbox" checked={mortos.has(a.id)} onChange={() => alternar(a.id)} />
                <span style={{ fontWeight: 700 }}>#{a.brinco}</span>
                {a.peso > 0 && <span style={ajuda}>{fmtKg(a.peso)}</span>}
              </label>
            ))}
          </div>
          <span style={ajuda}>
            {mortos.size > 0
              ? concordar(
                  `${mortos.size} morto(s) → status MORTO · ${vivos} chegaram vivos → ${statusFinal}`
                )
              : 'Nenhum marcado: todos chegaram vivos.'}
          </span>
        </div>

        {romaneio.tipo_destino !== 'TRANSFERENCIA' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
            <label htmlFor="chegada-prazo" style={rotulo}>
              Prazo para receber (dias)
            </label>
            <CampoNumero
              casas={0}
              id="chegada-prazo"
              className="tauze-input"
              min={0}
              max={720}
              value={prazo}
              onChange={(e) => setPrazo(e.target.value)}
            />
          </div>
        )}

        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
          <label htmlFor="chegada-obs" style={rotulo}>
            Observações <span style={{ fontWeight: 500 }}>(opcional)</span>
          </label>
          <textarea
            id="chegada-obs"
            className="tauze-input"
            rows={2}
            maxLength={300}
            value={obs}
            onChange={(e) => setObs(e.target.value)}
            placeholder="Ex.: animal caiu na carroceria, laudo anexado ao frigorífico"
            style={{ resize: 'vertical' }}
          />
        </div>

        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
          <button
            type="button"
            className="glass-btn secondary"
            disabled={saving}
            onClick={onClose}
            style={{ textTransform: 'none', fontWeight: 700 }}
          >
            Voltar
          </button>
          <button
            type="button"
            className="primary-btn"
            disabled={!valido || saving}
            onClick={() =>
              onConfirm({
                data_chegada: data,
                peso_chegada_kg: pesoNum,
                animais_mortos: [...mortos],
                observacao: obs.trim() || null,
                ...(romaneio.tipo_destino !== 'TRANSFERENCIA' && prazo.trim()
                  ? { prazo_dias: Math.max(0, parseInt(prazo, 10) || 0) }
                  : {}),
              })
            }
            style={{ textTransform: 'none', fontWeight: 700, opacity: !valido || saving ? 0.6 : 1 }}
          >
            {saving ? 'Concluindo…' : 'Confirmar conclusão'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
