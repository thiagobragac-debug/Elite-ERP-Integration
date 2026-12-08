import React, { useEffect, useMemo, useState } from 'react';
import ReactDOM from 'react-dom';
import { useQuery } from '@tanstack/react-query';
import { HandCoins } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { TIPO_DESTINO_LABEL, formatarDataBR } from '../../../utils/romaneio';
import {
  BASE_ACERTO_LABEL,
  PRECO_ACERTO_LABEL,
  calcularAcerto,
  funruralDoPercentual,
  parseValorBR,
  type BaseAcerto,
} from '../../../utils/acertoRomaneio';

/** Payload de public.registrar_acerto_romaneio (p_acerto). */
export interface DadosAcerto {
  base: BaseAcerto;
  data_acerto: string;
  data_vencimento: string | null;
  preco: number | null;
  peso_carcaca_kg: number | null;
  peso_vivo_kg: number | null;
  valor_bruto: number | null;
  bonificacoes: number;
  descontos: number;
  funrural: number;
  funrural_pct: number | null;
  observacao: string | null;
}

interface RomaneioAcertoModalProps {
  romaneio: any;
  saving?: boolean;
  onClose: () => void;
  onConfirm: (dados: DadosAcerto) => void;
}

const STATUS_FINAL: Record<string, string> = { ABATE: 'ABATIDO', VENDA: 'VENDIDO' };
const BASES: BaseAcerto[] = ['CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR'];

const hojeISO = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const brl = (v: number) =>
  new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(v);
const num = (v: number, casas = 1) =>
  v.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
const paraCampo = (v: unknown): string =>
  v === null || v === undefined || v === '' ? '' : String(v).replace('.', ',');

/**
 * Acerto de venda/abate: o que o comprador de fato pagou. Recalcula a conta a receber e o valor
 * de venda de cada animal. Pode ser refeito enquanto o título estiver pendente.
 */
export const RomaneioAcertoModal: React.FC<RomaneioAcertoModalProps> = ({
  romaneio,
  saving = false,
  onClose,
  onConfirm,
}) => {
  const jaAcertado = !!romaneio.acerto_data;
  const [base, setBase] = useState<BaseAcerto>(
    (romaneio.acerto_base as BaseAcerto) ||
      (romaneio.tipo_destino === 'ABATE' ? 'CARCACA' : 'PESO_VIVO')
  );
  const [data, setData] = useState<string>(romaneio.acerto_data || hojeISO());
  const [vencimento, setVencimento] = useState<string>(romaneio.acerto_vencimento || '');
  const [carcaca, setCarcaca] = useState(paraCampo(romaneio.peso_carcaca_kg));
  const [pesoVivo, setPesoVivo] = useState(
    paraCampo(romaneio.peso_vivo_acerto_kg ?? romaneio.peso_chegada_kg)
  );
  const [preco, setPreco] = useState(
    paraCampo(
      romaneio.preco_acerto ??
        (romaneio.tipo_destino === 'ABATE' ? romaneio.preco_por_arroba : null)
    )
  );
  const [valorBruto, setValorBruto] = useState(
    paraCampo(romaneio.acerto_base === 'VALOR' ? romaneio.valor_bruto : null)
  );
  const [bonificacoes, setBonificacoes] = useState(paraCampo(romaneio.valor_bonificacoes || null));
  const [descontos, setDescontos] = useState(paraCampo(romaneio.valor_descontos || null));
  const [funruralPct, setFunruralPct] = useState(paraCampo(romaneio.funrural_pct));
  const [funrural, setFunrural] = useState(paraCampo(romaneio.valor_funrural || null));
  const [obs, setObs] = useState<string>(romaneio.acerto_observacao || '');

  const statusFinal = STATUS_FINAL[romaneio.tipo_destino] || 'ABATIDO';

  // Animais que chegaram vivos e o peso de embarque deles (base do rendimento e do rateio).
  const { data: carga, isLoading } = useQuery({
    queryKey: ['romaneio_acerto_carga', romaneio.id],
    staleTime: 60 * 1000,
    queryFn: async () => {
      const { data: rows, error } = await supabase
        .from('romaneios_animais')
        .select('peso_embarque, animais(status)')
        .eq('romaneio_id', romaneio.id);
      if (error) {
        throw error;
      }
      const vivos = (rows || []).filter((r: any) => r.animais?.status === statusFinal);
      const todosComPeso = vivos.length > 0 && vivos.every((r: any) => Number(r.peso_embarque) > 0);
      return {
        animais: vivos.length,
        pesoEmbarqueKg: todosComPeso
          ? vivos.reduce((s: number, r: any) => s + Number(r.peso_embarque || 0), 0)
          : 0,
      };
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

  // Romaneio antigo sem a lista de animais: usa a quantidade do cabeçalho menos os mortos.
  const animais =
    carga && carga.animais > 0
      ? carga.animais
      : Math.max(Number(romaneio.animais_qtd || 0) - Number(romaneio.mortos_qtd || 0), 0);
  const pesoEmbarqueKg = carga?.pesoEmbarqueKg || 0;

  const precoNum = parseValorBR(preco);
  const carcacaNum = parseValorBR(carcaca);
  const pesoVivoNum = parseValorBR(pesoVivo);
  const valorBrutoNum = parseValorBR(valorBruto);
  const bonificacoesNum = parseValorBR(bonificacoes) ?? 0;
  const descontosNum = parseValorBR(descontos) ?? 0;
  const funruralPctNum = parseValorBR(funruralPct);
  const funruralNum = parseValorBR(funrural) ?? 0;

  const resultado = useMemo(
    () =>
      calcularAcerto({
        base,
        animais,
        pesoEmbarqueKg,
        pesoCarcacaKg: carcacaNum,
        pesoVivoKg: pesoVivoNum,
        preco: precoNum,
        valorBruto: valorBrutoNum,
        bonificacoes: bonificacoesNum,
        descontos: descontosNum,
        funrural: funruralNum,
      }),
    [
      base,
      animais,
      pesoEmbarqueKg,
      carcacaNum,
      pesoVivoNum,
      precoNum,
      valorBrutoNum,
      bonificacoesNum,
      descontosNum,
      funruralNum,
    ]
  );

  // Digitar o percentual preenche o valor retido (bruto + bonificações); o valor continua editável.
  const aoMudarFunruralPct = (texto: string) => {
    setFunruralPct(texto);
    const pct = parseValorBR(texto);
    if (pct === null) {
      return;
    }
    const retido = funruralDoPercentual(resultado.bruto + bonificacoesNum, pct);
    setFunrural(retido > 0 ? paraCampo(retido.toFixed(2)) : '');
  };

  const dataChegada = String(romaneio.data_chegada || '').slice(0, 10);
  const dataEmbarque = String(romaneio.data || '').slice(0, 10);
  const dataValida = !!data && data <= hojeISO() && (!dataChegada || data >= dataChegada);
  const vencimentoValido = !vencimento || !dataEmbarque || vencimento >= dataEmbarque;
  const pctValido = funruralPctNum === null || (funruralPctNum >= 0 && funruralPctNum <= 10);
  const erro =
    (!dataValida && 'A data do acerto não pode ser futura nem anterior à chegada.') ||
    (!vencimentoValido && 'O vencimento não pode ser anterior ao embarque.') ||
    (!pctValido && 'Percentual de Funrural/Senar inválido (0 a 10%).') ||
    (animais <= 0 && !isLoading && 'Este romaneio não tem animais vivos para acertar.') ||
    resultado.erro;
  const valido = !erro && !isLoading && obs.length <= 500;

  const estimado = Number(romaneio.valor_estimado || 0);
  const diferenca = resultado.liquido - estimado;

  const rotulo: React.CSSProperties = {
    fontSize: '12px',
    fontWeight: 700,
    color: 'hsl(var(--text-main))',
  };
  const ajuda: React.CSSProperties = { fontSize: '11px', color: 'hsl(var(--text-muted))' };
  const campo: React.CSSProperties = { display: 'flex', flexDirection: 'column', gap: '4px' };
  const duasColunas: React.CSSProperties = {
    display: 'grid',
    gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))',
    gap: '12px',
  };
  const linhaResumo: React.CSSProperties = {
    display: 'flex',
    justifyContent: 'space-between',
    gap: '12px',
    fontSize: '13px',
  };

  const confirmar = () =>
    onConfirm({
      base,
      data_acerto: data,
      data_vencimento: vencimento || null,
      preco: base === 'VALOR' ? null : precoNum,
      peso_carcaca_kg: base === 'CARCACA' ? carcacaNum : null,
      peso_vivo_kg: base === 'PESO_VIVO' ? pesoVivoNum : null,
      valor_bruto: base === 'VALOR' ? valorBrutoNum : null,
      bonificacoes: bonificacoesNum,
      descontos: descontosNum,
      funrural: funruralNum,
      funrural_pct: funruralPctNum,
      observacao: obs.trim() || null,
    });

  return ReactDOM.createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="romaneio-acerto-title"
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
          maxWidth: '620px',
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
          <HandCoins size={20} style={{ color: 'hsl(142 71% 45%)' }} />
          <h3
            id="romaneio-acerto-title"
            style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: 'hsl(var(--text-main))' }}
          >
            {jaAcertado ? 'Refazer acerto' : 'Acerto da venda'} — {romaneio.codigo || romaneio.id}
          </h3>
        </div>

        <p style={{ margin: 0, ...ajuda, fontSize: '13px', lineHeight: 1.5 }}>
          <strong>{romaneio.comprador || 'Comprador não informado'}</strong> ·{' '}
          {TIPO_DESTINO_LABEL[romaneio.tipo_destino] || romaneio.tipo_destino} ·{' '}
          {isLoading ? 'carregando animais…' : `${animais} cab. vivas`}
          {pesoEmbarqueKg > 0 ? ` · ${num(pesoEmbarqueKg, 0)} kg embarcados` : ''}
          {estimado > 0 ? ` · estimado ${brl(estimado)}` : ''}. O acerto atualiza a conta a receber
          e o valor de venda de cada animal.
        </p>

        <div style={campo}>
          <span style={rotulo}>Como o comprador pagou</span>
          <div style={{ display: 'flex', gap: '6px', flexWrap: 'wrap' }}>
            {BASES.map((b) => (
              <button
                key={b}
                type="button"
                aria-pressed={base === b}
                onClick={() => setBase(b)}
                style={{
                  padding: '8px 12px',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 700,
                  cursor: 'pointer',
                  border: `1px solid ${base === b ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                  background: base === b ? 'hsl(var(--brand) / 0.12)' : 'transparent',
                  color: base === b ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
                }}
              >
                {BASE_ACERTO_LABEL[b]}
              </button>
            ))}
          </div>
        </div>

        <div style={duasColunas}>
          {base === 'CARCACA' && (
            <div style={campo}>
              <label htmlFor="acerto-carcaca" style={rotulo}>
                Peso de carcaça total (kg)
              </label>
              <input
                id="acerto-carcaca"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={carcaca}
                onChange={(e) => setCarcaca(e.target.value)}
                placeholder="Soma do romaneio de abate"
              />
              {resultado.arrobas !== null && (
                <span style={ajuda}>
                  {num(resultado.arrobas, 2)} @
                  {resultado.rendimentoPct !== null
                    ? ` · rendimento real ${num(resultado.rendimentoPct, 2)}%`
                    : ''}
                </span>
              )}
            </div>
          )}
          {base === 'PESO_VIVO' && (
            <div style={campo}>
              <label htmlFor="acerto-peso-vivo" style={rotulo}>
                Peso vivo de balança (kg)
              </label>
              <input
                id="acerto-peso-vivo"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={pesoVivo}
                onChange={(e) => setPesoVivo(e.target.value)}
                placeholder="Peso total pago"
              />
              {resultado.arrobas !== null && (
                <span style={ajuda}>
                  {num(resultado.arrobas, 2)} @ vivas (30 kg)
                  {precoNum ? ` · ${brl(precoNum * 30)}/@ viva` : ''}
                </span>
              )}
            </div>
          )}
          {base !== 'VALOR' ? (
            <div style={campo}>
              <label htmlFor="acerto-preco" style={rotulo}>
                {PRECO_ACERTO_LABEL[base]}
              </label>
              <input
                id="acerto-preco"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={preco}
                onChange={(e) => setPreco(e.target.value)}
                placeholder="0,00"
              />
            </div>
          ) : (
            <div style={campo}>
              <label htmlFor="acerto-bruto" style={rotulo}>
                {PRECO_ACERTO_LABEL.VALOR}
              </label>
              <input
                id="acerto-bruto"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={valorBruto}
                onChange={(e) => setValorBruto(e.target.value)}
                placeholder="0,00"
              />
            </div>
          )}
        </div>

        <div style={duasColunas}>
          <div style={campo}>
            <label htmlFor="acerto-bonus" style={rotulo}>
              Bonificações (R$) <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-bonus"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={bonificacoes}
              onChange={(e) => setBonificacoes(e.target.value)}
              placeholder="Precocidade, rastreado, cota"
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-desc" style={rotulo}>
              Descontos (R$) <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-desc"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={descontos}
              onChange={(e) => setDescontos(e.target.value)}
              placeholder="Condenação, contusão, frete"
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-funrural-pct" style={rotulo}>
              Funrural/Senar retido (%) <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-funrural-pct"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={funruralPct}
              onChange={(e) => aoMudarFunruralPct(e.target.value)}
              placeholder="Ex.: 1,5"
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-funrural" style={rotulo}>
              Funrural/Senar retido (R$)
            </label>
            <input
              id="acerto-funrural"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={funrural}
              onChange={(e) => setFunrural(e.target.value)}
              placeholder="0,00"
            />
            <span style={ajuda}>
              Só quando o comprador desconta na nota. Confira com o contador.
            </span>
          </div>
        </div>

        <div style={duasColunas}>
          <div style={campo}>
            <label htmlFor="acerto-data" style={rotulo}>
              Data do acerto
            </label>
            <input
              id="acerto-data"
              type="date"
              className="tauze-input"
              value={data}
              min={dataChegada || undefined}
              max={hojeISO()}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-venc" style={rotulo}>
              Vencimento <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-venc"
              type="date"
              className="tauze-input"
              value={vencimento}
              min={dataEmbarque || undefined}
              onChange={(e) => setVencimento(e.target.value)}
            />
            <span style={ajuda}>Em branco, mantém o vencimento atual do título.</span>
          </div>
        </div>

        <div
          style={{
            border: '1px solid hsl(var(--border))',
            borderRadius: '14px',
            padding: '12px 14px',
            display: 'flex',
            flexDirection: 'column',
            gap: '6px',
            color: 'hsl(var(--text-main))',
          }}
        >
          <div style={linhaResumo}>
            <span>Valor bruto</span>
            <strong>{brl(resultado.bruto)}</strong>
          </div>
          {resultado.bonificacoes > 0 && (
            <div style={linhaResumo}>
              <span>Bonificações</span>
              <span>+ {brl(resultado.bonificacoes)}</span>
            </div>
          )}
          {resultado.descontos > 0 && (
            <div style={linhaResumo}>
              <span>Descontos</span>
              <span>− {brl(resultado.descontos)}</span>
            </div>
          )}
          {resultado.funrural > 0 && (
            <div style={linhaResumo}>
              <span>Funrural/Senar retido</span>
              <span>− {brl(resultado.funrural)}</span>
            </div>
          )}
          <div
            style={{
              ...linhaResumo,
              borderTop: '1px solid hsl(var(--border))',
              paddingTop: '8px',
              fontSize: '15px',
            }}
          >
            <strong>Líquido a receber</strong>
            <strong style={{ color: 'hsl(142 71% 40%)' }}>
              {brl(Math.max(resultado.liquido, 0))}
            </strong>
          </div>
          {estimado > 0 && resultado.liquido > 0 && (
            <span style={ajuda}>
              {diferenca >= 0 ? 'Acima' : 'Abaixo'} do estimado em {brl(Math.abs(diferenca))} (
              {num((Math.abs(diferenca) / estimado) * 100, 1)}%)
              {animais > 0 ? ` · ${brl(resultado.liquido / animais)} por cabeça` : ''}
            </span>
          )}
        </div>

        <div style={campo}>
          <label htmlFor="acerto-obs" style={rotulo}>
            Observações <span style={{ fontWeight: 500 }}>(opcional)</span>
          </label>
          <textarea
            id="acerto-obs"
            className="tauze-input"
            rows={2}
            maxLength={500}
            value={obs}
            onChange={(e) => setObs(e.target.value)}
            placeholder="Ex.: 2 carcaças com contusão, classificação, número do romaneio de abate"
            style={{ resize: 'vertical' }}
          />
        </div>

        {erro && (
          <span role="alert" style={{ ...ajuda, fontSize: '12px', color: 'hsl(348 83% 47%)' }}>
            {erro}
          </span>
        )}
        {jaAcertado && (
          <span style={ajuda}>
            Acerto anterior em {formatarDataBR(romaneio.acerto_data)}:{' '}
            {brl(Number(romaneio.valor_liquido || 0))}. Confirmar substitui esse valor.
          </span>
        )}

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
            onClick={confirmar}
            style={{ textTransform: 'none', fontWeight: 700, opacity: !valido || saving ? 0.6 : 1 }}
          >
            {saving ? 'Gravando…' : 'Confirmar acerto'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
