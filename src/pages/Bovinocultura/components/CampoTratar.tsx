import { concordar } from '../../../lib/concordar';
import React, { useEffect, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { salvarManejoSanitario } from '../../../lib/offlineJobHandlers';
import { chaveListaCampo, listaComCache } from '../../../lib/listaComCache';
import { buscarProdutosDoCarrinho } from '../../../lib/carrinhoCampo';
import {
  SANITARIO_VAZIO,
  comUuidEstavel,
  erroSanitario,
  montarItensSanitarios,
} from '../../../utils/curral';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { guardarNoCampo, lerDeHoje, tipoPeloProduto } from '../../../lib/campoMemoria';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { hojeBrasilia } from '../../../utils/date';
import { resumoDaDose } from '../../../utils/dose';

export type Manejo = typeof SANITARIO_VAZIO;

interface Props {
  tenantId: string;
  fazendaPadrao: string;
  animais: { id: string; fazenda_id?: string | null; peso_atual?: number | null }[];
  onFeito: () => void;
  /** O que foi preenchido, para voltar à escolha dos animais e seguir de onde parou. */
  rascunho: Manejo | null;
  onRascunho: (m: Manejo) => void;
  /** Tela larga: quem foi escolhido, à esquerda. */
  children?: React.ReactNode;
}

const TIPOS: Record<string, string> = {
  vacina: 'Vacina',
  vermifugo: 'Vermífugo',
  tratamento: 'Tratamento',
};

/** Vacinar/tratar os animais escolhidos; sem sinal fica na fila como o manejo de sempre. */
export const CampoTratar: React.FC<Props> = ({
  tenantId,
  fazendaPadrao,
  animais,
  onFeito,
  rascunho,
  onRascunho,
  children,
}) => {
  // o produto do dia já vem escolhido no próximo animal, com a dose e o frasco
  const memoria = `manejo:${tenantId}`;
  const [s, setS] = useState<Manejo>(() => ({
    ...SANITARIO_VAZIO,
    ...(rascunho ?? lerDeHoje<Manejo>(memoria)),
    ativo: true,
  }));
  useEffect(() => {
    onRascunho(s);
  }, [onRascunho, s]);
  const [produtos, setProdutos] = useState<any[]>([]);
  const [salvando, setSalvando] = useState(false);
  const uuidsRef = useRef(new Map<string, string>());

  useEffect(() => {
    void listaComCache<any>(
      chaveListaCampo('carrinho_produtos', tenantId, 'bovinocultura_sanidade', 'consumption'),
      () => buscarProdutosDoCarrinho(tenantId, 'bovinocultura_sanidade', 'consumption')
    ).then((r) => {
      const lista = r.data ?? [];
      setProdutos(lista);
      // o lembrado saiu do estoque ou do cadastro: escolhe de novo
      setS((p) =>
        p.produto_id && !lista.some((x) => x.id === p.produto_id)
          ? { ...SANITARIO_VAZIO, ativo: true }
          : p
      );
    });
  }, [tenantId]);

  const produto = produtos.find((p) => p.id === s.produto_id);
  const unidade = produto?.unidade as string | undefined;
  // o cadastro não diz a carência: pergunta uma vez, e o que a pessoa informou vale para o dia
  const [lembrado, setLembrado] = useState(!!s.produto_id);
  const pedeCarencia = !lembrado && !!produto && produto.carencia_abate_dias == null;
  const carencia = parseInt(s.carencia_dias, 10) || 0;
  const resumoDoManejo = [
    TIPOS[s.tipo] ?? s.tipo,
    s.titulo !== s.produto && s.titulo,
    carencia > 0 ? `carência de ${carencia} ${carencia === 1 ? 'dia' : 'dias'}` : 'sem carência',
    s.lote_produto && `frasco ${s.lote_produto}`,
  ]
    .filter(Boolean)
    .join(', ');

  /** Outro produto: dose e frasco eram do anterior; o resto vem do cadastro. */
  const escolherProduto = (id: string) => {
    const prod = produtos.find((x) => x.id === id);
    const nome = prod?.nome ?? '';
    setLembrado(false);
    setS({
      ...SANITARIO_VAZIO,
      ativo: true,
      produto_id: id,
      produto: nome,
      titulo: nome,
      tipo: tipoPeloProduto(`${nome} ${prod?.categorias_sistema?.nome ?? ''}`),
      carencia_dias: String(prod?.carencia_abate_dias ?? 0),
    });
  };
  const resumo = s.produto_id
    ? resumoDaDose(
        s.dose,
        animais.map((a) => a.peso_atual),
        unidade
      )
    : null;

  const salvar = async () => {
    const data = hojeBrasilia();
    // a descrição fica recolhida: em branco, vale o nome do produto
    const manejo = { ...s, titulo: s.titulo.trim() || s.produto };
    let erro = s.produto_id ? erroSanitario(manejo, data, unidade) : 'Escolha o produto.';
    if (!erro && Number(s.carencia_dias) < 0) {
      erro = 'A carência não pode ser negativa.';
    }
    if (erro) {
      toast.error(
        erro.replace(/^Manejo sanitário: (.)/, (_, letra: string) => letra.toUpperCase())
      );
      return;
    }
    const grupos = montarItensSanitarios(manejo, animais, data, fazendaPadrao);
    if (grupos.some((g) => !g.fazendaId)) {
      toast.error('Escolha uma fazenda no menu antes de registrar.');
      return;
    }
    setSalvando(true);
    try {
      let naFila = false;
      for (const g of grupos) {
        // eslint-disable-next-line no-await-in-loop
        const r = await salvarManejoSanitario(
          comUuidEstavel(
            g.itens.map((i) => ({ ...i, observacao: 'Lançado no Campo' })),
            g.fazendaId,
            uuidsRef.current
          ),
          { tenantId, fazendaId: g.fazendaId }
        );
        naFila = naFila || r === 'queued';
      }
      uuidsRef.current.clear();
      guardarNoCampo(memoria, s);
      toast.success(
        naFila ? 'Guardado neste aparelho: será enviado quando houver sinal.' : 'Manejo registrado.'
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível registrar.');
    } finally {
      setSalvando(false);
    }
  };

  const texto = (
    k: 'titulo' | 'dose' | 'carencia_dias' | 'lote_produto' | 'validade_produto',
    rotulo: string,
    tipo = 'text'
  ) => (
    <label>
      {rotulo}
      <input
        className="tauze-input"
        type={tipo}
        value={s[k]}
        onChange={(e) => setS((p) => ({ ...p, [k]: e.target.value }))}
      />
    </label>
  );

  return (
    <form
      className="campo-form campo-painel"
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
    >
      {children}
      <div className="campo-acao">
        <label>
          Produto do estoque
          <select
            className="tauze-input"
            value={s.produto_id}
            onChange={(e) => escolherProduto(e.target.value)}
          >
            <option value="">Escolha o produto</option>
            {produtos.map((p) => (
              <option key={p.id} value={p.id}>
                {p.nome}
              </option>
            ))}
          </select>
        </label>
        {texto('dose', 'Dose (ex.: 5 ml ou 1 ml/50 kg)')}
        {resumo && (
          <p role="status" className="campo-ganho">
            {resumo}
          </p>
        )}
        {pedeCarencia && (
          <>
            {texto('carencia_dias', 'Carência de abate (dias)', 'number')}
            <p className="campo-aviso" data-atencao>
              Este produto está sem carência no cadastro. Confira na bula.
            </p>
          </>
        )}
        {s.produto_id && (
          <MaisDados resumo={resumoDoManejo}>
            <label>
              O que é
              <select
                className="tauze-input"
                value={s.tipo}
                onChange={(e) => setS((p) => ({ ...p, tipo: e.target.value }))}
              >
                {Object.entries(TIPOS).map(([v, nome]) => (
                  <option key={v} value={v}>
                    {nome}
                  </option>
                ))}
              </select>
            </label>
            {!pedeCarencia && texto('carencia_dias', 'Carência de abate (dias)', 'number')}
            {texto('titulo', 'Descrição')}
            {texto('lote_produto', 'Lote do frasco')}
            {texto('validade_produto', 'Validade do frasco', 'date')}
          </MaisDados>
        )}
      </div>
      <PeDoCampo>
        <button type="submit" className="primary-btn" disabled={salvando || animais.length === 0}>
          {salvando ? 'Salvando…' : concordar(`Registrar em ${animais.length} animal(is)`)}
        </button>
      </PeDoCampo>
    </form>
  );
};
