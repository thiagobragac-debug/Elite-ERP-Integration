import { usaMetasDoGado } from '../../../constants/especies';
import React from 'react';
import { Users, Home, ShoppingCart, Gift, FileText, DollarSign } from 'lucide-react';
import { SearchableSelect } from '../SearchableSelect';
import { CampoValorImplantacao } from '../CampoValorImplantacao';
import { numeroBr } from '../../../utils/numeroDigitado';
import { valorPorCabeca, type UnidadeValor } from '../../../utils/valorImplantacao';
import { CampoMoeda } from '../../Form/CampoNumero';

interface OriginSectionProps {
  formData: any;
  setFormData: (data: any) => void;
  custoArroba: string | null;
  fornecedores: any[];
  /** REB-24: procura mãe (F) / pai (M) pelo brinco no cadastro */
  buscarGenitor?: (
    brinco: string,
    sexo: 'M' | 'F'
  ) => Promise<{ id: string; brinco: string } | { ambiguo: number } | null>;
  /** Tropa: mãe e pai são achados pelo nome ou pela marca. */
  peloNome?: boolean;
}

export const OriginSection: React.FC<OriginSectionProps> = ({
  formData,
  setFormData,
  custoArroba,
  fornecedores,
  buscarGenitor,
  peloNome = false,
}) => {
  const qual = peloNome ? 'Nome ou marca' : 'Brinco';
  const [avisoMae, setAvisoMae] = React.useState('');
  const [avisoPai, setAvisoPai] = React.useState('');
  // V-11: animal nascido aqui antes do sistema também precisa de valor de origem
  const [unidade, setUnidade] = React.useState<UnidadeValor>('CAB');
  const [precoArroba, setPrecoArroba] = React.useState<number | null>(null);
  const pesoInicial = numeroBr(formData.peso_inicial) || 0;
  const mudarValor = (preco: number | null, u: UnidadeValor) => {
    setUnidade(u);
    setPrecoArroba(u === 'ARROBA' ? preco : null);
    const valor = valorPorCabeca(preco, u, pesoInicial);
    setFormData({ ...formData, valor_compra: valor === null ? '' : String(valor) });
  };
  const vincular = async (campo: 'mae' | 'pai') => {
    const brinco = String(formData[`${campo}_brinco`] || '').trim();
    const setAviso = campo === 'mae' ? setAvisoMae : setAvisoPai;
    if (!brinco || !buscarGenitor) {
      setFormData((f: any) => ({ ...f, [`${campo}_id`]: '' }));
      setAviso('');
      return;
    }
    const resposta = await buscarGenitor(brinco, campo === 'mae' ? 'F' : 'M');
    const repetido = resposta && 'ambiguo' in resposta ? resposta.ambiguo : 0;
    const achado = resposta && 'id' in resposta ? resposta : null;
    setFormData((f: any) => ({ ...f, [`${campo}_id`]: achado?.id ?? '' }));
    setAviso(
      achado
        ? `Vinculado ao cadastro (#${achado.brinco}).`
        : repetido
          ? `Há ${repetido} animais com este brinco: fica só como texto. Corrija o brinco repetido para vincular.`
          : `${campo === 'mae' ? 'Nenhuma fêmea' : 'Nenhum macho'} com este brinco no cadastro: fica só como texto.`
    );
  };
  // Preço por @ digitado antes do peso (ou peso corrigido depois): refaz a conta, senão o valor se perdia
  React.useEffect(() => {
    if (unidade !== 'ARROBA' || precoArroba === null) {
      return;
    }
    const valor = valorPorCabeca(precoArroba, 'ARROBA', pesoInicial);
    setFormData((f: any) => ({ ...f, valor_compra: valor === null ? '' : String(valor) }));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [pesoInicial]);

  return (
    <>
      <div className="tauze-field-group">
        <label className="tauze-label">
          <Users size={14} /> Origem do Animal
        </label>
        <div className="tauze-form-radio-group" style={{ gridTemplateColumns: 'repeat(3, 1fr)' }}>
          <div
            className={`tauze-form-radio-item ${formData.origem === 'Nascido' ? 'active' : ''}`}
            onClick={() => setFormData({ ...formData, origem: 'Nascido' })}
          >
            <Home size={14} />
            <span>Nascido na Fazenda</span>
          </div>
          <div
            className={`tauze-form-radio-item ${formData.origem === 'Comprado' ? 'active-comprado' : ''}`}
            onClick={() => setFormData({ ...formData, origem: 'Comprado' })}
          >
            <ShoppingCart size={14} />
            <span>Comprado (Entrada)</span>
          </div>
          <div
            className={`tauze-form-radio-item ${formData.origem === 'Doação' ? 'active-doacao' : ''}`}
            onClick={() => setFormData({ ...formData, origem: 'Doação' })}
          >
            <Gift size={14} />
            <span>Doação</span>
          </div>
        </div>
      </div>

      {/* Genealogia vale para qualquer origem: comprado também tem mãe/pai conhecidos */}
      {formData.origem === 'Nascido' && formData.mae_brinco && (
        <p style={{ margin: '0 0 8px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Este cadastro não registra o parto da matriz. Para ela deixar de constar prenha, lance o
          parto em Campo &gt; Nasceu ou em Reprodução: a cria é cadastrada junto, com mãe, pai e
          raça.
        </p>
      )}

      {formData.origem === 'Nascido' && (
        <div className="tauze-input-grid grid-col-4">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Users size={14} /> {qual} da Mãe
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder={`${qual} da mãe`}
              value={formData.mae_brinco}
              onChange={(e) =>
                setFormData({ ...formData, mae_brinco: e.target.value.toUpperCase(), mae_id: '' })
              }
              onBlur={() => vincular('mae')}
            />
            {avisoMae && <small style={{ color: '#64748b' }}>{avisoMae}</small>}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Users size={14} /> {qual} do Pai
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder={`${qual} do pai`}
              value={formData.pai_brinco}
              onChange={(e) =>
                setFormData({ ...formData, pai_brinco: e.target.value.toUpperCase(), pai_id: '' })
              }
              onBlur={() => vincular('pai')}
            />
            {avisoPai && <small style={{ color: '#64748b' }}>{avisoPai}</small>}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Tipo de Parto</label>
            <select
              className="tauze-input"
              value={formData.tipo_parto || ''}
              onChange={(e) => setFormData({ ...formData, tipo_parto: e.target.value })}
            >
              <option value="">Selecionar...</option>
              <option value="Normal">Normal</option>
              <option value="Distócico">Distócico (Com Ajuda)</option>
              <option value="Cesárea">Cesárea</option>
            </select>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Tipo de Concepção</label>
            <select
              className="tauze-input"
              value={formData.tipo_concepcao || ''}
              onChange={(e) => setFormData({ ...formData, tipo_concepcao: e.target.value })}
            >
              <option value="">Selecionar...</option>
              <option value="Monta Natural">Monta Natural</option>
              <option value="IATF">IATF (Inseminação)</option>
              <option value="FIV/TE">FIV / TE</option>
            </select>
          </div>
        </div>
      )}

      {formData.origem === 'Nascido' && (
        <CampoValorImplantacao
          id="valor-implantacao"
          rotulo="Valor do animal na implantação (opcional)"
          preco={unidade === 'ARROBA' ? precoArroba : Number(formData.valor_compra) || null}
          unidade={unidade}
          comArroba={!peloNome}
          onChange={mudarValor}
          ajuda={
            unidade === 'ARROBA' && !pesoInicial
              ? 'Informe o peso de entrada para calcular o valor pela arroba.'
              : 'Só para animal que já estava na fazenda quando você começou a usar o sistema. Sem valor, a margem na venda aparece maior do que a real.'
          }
        />
      )}

      {formData.origem === 'Comprado' && (
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Fornecedor / Vendedor
            </label>
            <SearchableSelect
              value={formData.fornecedor}
              onChange={(val) => {
                const f = fornecedores.find((x) => x.nome === val);
                setFormData({ ...formData, fornecedor: val, fornecedor_id: f?.id ?? '' });
              }}
              options={[
                { value: '', label: 'Selecionar ou digitar fornecedor...' },
                ...fornecedores.map((f) => ({ value: f.nome, label: f.nome })),
              ]}
              creatable={true}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Nota Fiscal (NF)
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Nº da Nota Fiscal"
              value={formData.nota_fiscal}
              onChange={(e) => setFormData({ ...formData, nota_fiscal: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label
              className="tauze-label"
              style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
            >
              <span style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                <DollarSign size={14} /> Valor de Compra (R$)
              </span>
              {custoArroba && !peloNome && (
                <span
                  style={{
                    padding: '2px 8px',
                    fontSize: '10px',
                    background: 'hsl(var(--brand)/0.1)',
                    color: 'hsl(var(--brand))',
                    borderRadius: '4px',
                    fontWeight: 800,
                  }}
                >
                  {custoArroba} / @ viva (30 kg)
                </span>
              )}
            </label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder="0.00"
              value={formData.valor_compra}
              onChange={(e) => setFormData({ ...formData, valor_compra: e.target.value })}
            />
          </div>
        </div>
      )}

      {formData.origem === 'Doação' && (
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Gift size={14} /> Doador
            </label>
            <SearchableSelect
              value={formData.doador}
              onChange={(val) => {
                const f = fornecedores.find((x) => x.nome === val);
                setFormData({ ...formData, doador: val, fornecedor_id: f?.id ?? '' });
              }}
              options={[
                { value: '', label: 'Selecionar ou digitar doador...' },
                ...fornecedores.map((f) => ({ value: f.nome, label: f.nome })),
              ]}
              creatable={true}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Nota Fiscal (NF)
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Nº da Nota Fiscal"
              value={formData.nota_fiscal}
              onChange={(e) => setFormData({ ...formData, nota_fiscal: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Valor Estimado (R$)
            </label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder="0.00"
              value={formData.valor_compra}
              onChange={(e) => setFormData({ ...formData, valor_compra: e.target.value })}
            />
          </div>
        </div>
      )}

      {formData.origem !== 'Nascido' && (
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">{qual} da Mãe (se conhecida)</label>
            <input
              className="tauze-input"
              type="text"
              value={formData.mae_brinco}
              onChange={(e) =>
                setFormData({ ...formData, mae_brinco: e.target.value.toUpperCase(), mae_id: '' })
              }
              onBlur={() => vincular('mae')}
            />
            {avisoMae && <small style={{ color: '#64748b' }}>{avisoMae}</small>}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">{qual} do Pai (se conhecido)</label>
            <input
              className="tauze-input"
              type="text"
              value={formData.pai_brinco}
              onChange={(e) =>
                setFormData({ ...formData, pai_brinco: e.target.value.toUpperCase(), pai_id: '' })
              }
              onBlur={() => vincular('pai')}
            />
            {avisoPai && <small style={{ color: '#64748b' }}>{avisoPai}</small>}
          </div>
        </div>
      )}

      {!formData.pai_id && (
        <div className="tauze-field-group">
          <label className="tauze-label">
            {peloNome || !usaMetasDoGado(formData.especie_id) ? 'Reprodutor' : 'Touro'} de fora /
            sêmen (nome ou partida)
          </label>
          <input
            className="tauze-input"
            type="text"
            placeholder="Reprodutor que não está no cadastro"
            value={formData.pai_nome_externo}
            onChange={(e) => setFormData({ ...formData, pai_nome_externo: e.target.value })}
          />
        </div>
      )}

      {/* SISBOV e PNIB são do gado */}
      {!peloNome && (
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">Identificação oficial</label>
            <select
              className="tauze-input"
              value={formData.id_oficial_tipo || ''}
              onChange={(e) => setFormData({ ...formData, id_oficial_tipo: e.target.value })}
            >
              <option value="">Sem identificação oficial</option>
              <option value="SISBOV">SISBOV</option>
              <option value="PNIB">PNIB</option>
              <option value="OUTRO">Outro</option>
            </select>
          </div>
          {formData.id_oficial_tipo && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">Número (15 dígitos)</label>
                <input
                  className="tauze-input"
                  type="text"
                  inputMode="numeric"
                  maxLength={15}
                  value={formData.id_oficial}
                  onChange={(e) =>
                    setFormData({ ...formData, id_oficial: e.target.value.replace(/\D/g, '') })
                  }
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Data da identificação</label>
                <input
                  className="tauze-input"
                  type="date"
                  value={formData.id_oficial_data}
                  onChange={(e) => setFormData({ ...formData, id_oficial_data: e.target.value })}
                />
              </div>
            </>
          )}
        </div>
      )}

      {formData.origem === 'Comprado' && (
        <small style={{ color: '#64748b' }}>
          Para gerar contas a pagar da compra, use Compras de animais; este cadastro só registra o
          animal.
        </small>
      )}
    </>
  );
};
