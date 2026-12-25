import React, { useRef } from 'react';
import { Link } from 'react-router-dom';
import toast from 'react-hot-toast';
import { CabecalhoDaTarefa, PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { DateInput } from '../../../components/Form/DateInput';
import { ATRIBUTO_CAMPO_INVALIDO } from '../../../components/Layout/painelContexto';
import {
  MAX_FAIXAS_APARTACAO,
  TIPOS_PESAGEM,
  faixaValida,
  faixasSobrepostas,
  type FaixaApartacao,
  type TipoPesagem,
} from '../../../utils/curral';

export interface Ajustes {
  /** Vazio = hoje. */
  data: string;
  tipo: TipoPesagem;
  emJejum: boolean;
  faixas: FaixaApartacao[];
}

/** Data, tipo, jejum, apartação e balança: valem para todos os animais até a pessoa mudar. */
export const AjustesDaPesagem: React.FC<{
  valor: Ajustes;
  hoje: string;
  lotes: { id: string; nome: string }[];
  balancaLigada: boolean;
  onChange: React.Dispatch<React.SetStateAction<Ajustes>>;
  onBalanca: () => void;
  onPronto: () => void;
  children: React.ReactNode;
}> = ({ valor, hoje, lotes, balancaLigada, onChange, onBalanca, onPronto, children }) => {
  const mudar = (p: Partial<Ajustes>) => onChange((a) => ({ ...a, ...p }));
  const mudarFaixa = (i: number, p: Partial<FaixaApartacao>) =>
    onChange((a) => ({ ...a, faixas: a.faixas.map((f, j) => (j === i ? { ...f, ...p } : f)) }));

  const formulario = useRef<HTMLFormElement>(null);

  const pronto = () => {
    const preenchidas = valor.faixas.filter((f) => f.min || f.max || f.loteId);
    if (formulario.current?.querySelector(`[${ATRIBUTO_CAMPO_INVALIDO}]`)) {
      toast.error('Essa data não existe. Corrija antes de continuar.');
      return;
    }
    if (valor.data > hoje) {
      toast.error('A data da pesagem não pode ser futura.');
      return;
    }
    if (preenchidas.some((f) => !faixaValida(f))) {
      toast.error('Complete a apartação: o lote e pelo menos um peso, com o primeiro menor.');
      return;
    }
    if (faixasSobrepostas(preenchidas).length > 0) {
      toast.error('Duas faixas de peso se cruzam: o mesmo peso não pode ir para dois lotes.');
      return;
    }
    mudar({ faixas: preenchidas });
    onPronto();
  };

  return (
    <>
      <CabecalhoDaTarefa titulo="Ajustes da pesagem" onVoltar={pronto}>
        Valem para os próximos animais
      </CabecalhoDaTarefa>
      <form
        ref={formulario}
        className="campo-form"
        onSubmit={(e) => {
          e.preventDefault();
          pronto();
        }}
      >
        <div className="campo-dois">
          <label>
            Data
            <DateInput
              required
              inputMode="numeric"
              value={valor.data || hoje}
              onChange={(e) => {
                // vazio aqui é data que não existe (31/02): não pode virar hoje sem a pessoa ver
                if (e.target.value) {
                  mudar({ data: e.target.value === hoje ? '' : e.target.value });
                }
              }}
            />
          </label>
          <label>
            Tipo
            <select
              className="tauze-input"
              value={valor.tipo}
              onChange={(e) => mudar({ tipo: e.target.value as TipoPesagem })}
            >
              {TIPOS_PESAGEM.map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
          </label>
        </div>
        <label className="campo-marcar">
          <input
            type="checkbox"
            checked={valor.emJejum}
            onChange={(e) => mudar({ emJejum: e.target.checked })}
          />
          Animais em jejum
        </label>
        <fieldset>
          <legend>Apartar pelo peso</legend>
          <p className="campo-aviso">Ao salvar, o animal vai para o lote da faixa dele.</p>
          {valor.faixas.map((f, i) => (
            // a faixa não tem id: a posição é a identidade dela
            <div key={`faixa-${i + 1}`} className="campo-faixa">
              <label>
                De (kg)
                <CampoNumero
                  casas={1}
                  className="tauze-input"
                  value={f.min}
                  onChange={(e) => mudarFaixa(i, { min: e.target.value })}
                />
              </label>
              <label>
                Até menos de (kg)
                <CampoNumero
                  casas={1}
                  className="tauze-input"
                  value={f.max}
                  onChange={(e) => mudarFaixa(i, { max: e.target.value })}
                />
              </label>
              <label>
                Vai para o lote
                <select
                  className="tauze-input"
                  value={f.loteId}
                  onChange={(e) => mudarFaixa(i, { loteId: e.target.value })}
                >
                  <option value="">Escolha o lote</option>
                  {lotes.map((l) => (
                    <option key={l.id} value={l.id}>
                      {l.nome}
                    </option>
                  ))}
                </select>
              </label>
              <button
                type="button"
                className="campo-link"
                onClick={() => mudar({ faixas: valor.faixas.filter((_, j) => j !== i) })}
              >
                Tirar faixa
              </button>
            </div>
          ))}
          {valor.faixas.length < MAX_FAIXAS_APARTACAO && (
            <button
              type="button"
              className="campo-link"
              onClick={() => mudar({ faixas: [...valor.faixas, { min: '', max: '', loteId: '' }] })}
            >
              Adicionar faixa de peso
            </button>
          )}
        </fieldset>
        <div className="campo-linha">
          <div>{balancaLigada ? 'Balança ligada' : 'Balança não ligada'}</div>
          <button type="button" className="campo-link" onClick={onBalanca}>
            {balancaLigada ? 'Ver balança' : 'Ligar balança'}
          </button>
        </div>
        <Link className="campo-link" to="/rebanho/pesagem">
          Pesar muitos de uma vez em Pesagens & GMD
        </Link>
        <PeDoCampo>
          <button type="submit" className="primary-btn">
            Pronto
          </button>
        </PeDoCampo>
      </form>
      {children}
    </>
  );
};
