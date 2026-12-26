import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { Trash2, Trophy } from 'lucide-react';
import { DateInput } from '../../components/Form/DateInput';
import { SidePanel } from '../../components/Layout/SidePanel';
import { useConfirm } from '../../contexts/ConfirmContext';
import { getTodayStr } from '../../utils/date';
import type { PotroDoHaras } from '../../utils/harasRegistros';
import { Observacao } from './CamposDosPaineis';
import { useGravarRegistro } from './useRegistrosDoHaras';

const CampoDeDia: React.FC<{
  id: string;
  rotulo: string;
  valor: string;
  max?: string;
  aoMudar: (dia: string) => void;
}> = ({ id, rotulo, valor, max, aoMudar }) => (
  <div className="tauze-field-group">
    <label className="tauze-label" htmlFor={id}>
      {rotulo}
    </label>
    <DateInput
      id={id}
      className="tauze-input"
      value={valor}
      max={max}
      onChange={(e) => aoMudar(e.target.value)}
    />
  </div>
);

/** Começa, acompanha e termina a doma. Com o dia do fim, o potro passa para Prontos. */
export const PainelDaDoma: React.FC<{ potro: PotroDoHaras; aoFechar: () => void }> = ({
  potro,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const { confirm } = useConfirm();
  const { gravar, salvando } = useGravarRegistro();
  const nova = !potro.doma;
  const [inicio, setInicio] = useState(potro.doma?.inicio ?? hoje);
  const [previsao, setPrevisao] = useState(potro.doma?.previsao ?? '');
  const [fim, setFim] = useState(potro.doma?.fim ?? '');
  const [domador, setDomador] = useState(potro.doma?.domador ?? '');
  const [observacao, setObservacao] = useState(potro.doma?.observacao ?? '');

  const salvar = async () => {
    const erro =
      !inicio || inicio > hoje
        ? 'Confira o início da doma: a data não pode ficar vazia nem ser futura.'
        : (previsao && previsao < inicio) || (fim && fim < inicio)
          ? 'O fim da doma não pode ser antes do início.'
          : fim > hoje
            ? 'O fim da doma não pode ser futuro. Use a previsão.'
            : null;
    if (erro) {
      toast.error(erro);
      return;
    }
    const ok = await gravar(
      'haras_doma_salvar',
      { p_animal: potro.id, p_dados: { inicio, previsao, fim, domador, observacao } },
      fim
        ? `${potro.nome} está pronto.`
        : nova
          ? `${potro.nome} entrou em doma.`
          : `Doma de ${potro.nome} gravada.`
    );
    if (ok) {
      aoFechar();
    }
  };

  const tirar = async () => {
    const sim = await confirm({
      title: `Tirar a doma de ${potro.nome}?`,
      description: 'O potro volta para Desmamados. Use quando a doma foi lançada por engano.',
      confirmText: 'Tirar a doma',
      variant: 'danger',
    });
    if (
      sim &&
      (await gravar(
        'haras_doma_salvar',
        { p_animal: potro.id, p_dados: null },
        `Doma de ${potro.nome} retirada.`
      ))
    ) {
      aoFechar();
    }
  };

  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title={nova ? `Começar a doma de ${potro.nome}` : `Doma de ${potro.nome}`}
      subtitle={
        nova
          ? 'O potro passa para Em doma.'
          : 'Informe o dia em que terminou para passar o potro para Prontos.'
      }
      icon={Trophy}
      submitLabel="Gravar"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <div className="tauze-input-grid grid-col-2">
          <CampoDeDia
            id="doma-inicio"
            rotulo="Começou em"
            valor={inicio}
            max={hoje}
            aoMudar={setInicio}
          />
          <CampoDeDia
            id="doma-previsao"
            rotulo="Previsão de término (opcional)"
            valor={previsao}
            aoMudar={setPrevisao}
          />
          {!nova && (
            <CampoDeDia
              id="doma-fim"
              rotulo="Terminou em (vazio se continua)"
              valor={fim}
              max={hoje}
              aoMudar={setFim}
            />
          )}
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="doma-domador">
              Domador (opcional)
            </label>
            <input
              id="doma-domador"
              className="tauze-input"
              maxLength={120}
              value={domador}
              onChange={(e) => setDomador(e.target.value)}
            />
          </div>
        </div>
        <Observacao valor={observacao} aoMudar={setObservacao} />
        {!nova && (
          <div>
            <button type="button" className="glass-btn secondary" onClick={tirar}>
              <Trash2 size={16} /> Tirar a doma
            </button>
          </div>
        )}
      </section>
    </SidePanel>
  );
};
