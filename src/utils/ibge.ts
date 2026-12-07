/**
 * Consulta do código IBGE (7 dígitos) de um município pelo nome e UF, via BrasilAPI
 * (mesma API já usada para CEP e CNPJ). A lista de cada UF fica em cache na sessão.
 */
import { normalizarTexto } from './lcdprCadastro';

export interface MunicipioIBGE {
  nome: string;
  codigo_ibge: string;
}

/** Procura o município pelo nome (sem acento/maiúsculas). `null` quando não há correspondência exata. */
export const acharMunicipio = (lista: MunicipioIBGE[], cidade: string): MunicipioIBGE | null => {
  const alvo = normalizarTexto(cidade);
  if (!alvo) {
    return null;
  }
  return lista.find((m) => normalizarTexto(m.nome) === alvo) ?? null;
};

const cache = new Map<string, MunicipioIBGE[]>();

export const buscarCodigoMunicipioIBGE = async (uf: string, cidade: string): Promise<string> => {
  const sigla = uf.trim().toUpperCase();
  if (!/^[A-Z]{2}$/.test(sigla)) {
    throw new Error('Informe a UF (2 letras) para buscar o código IBGE.');
  }
  if (!cidade.trim()) {
    throw new Error('Informe o município para buscar o código IBGE.');
  }
  let lista = cache.get(sigla);
  if (!lista) {
    const resp = await fetch(`https://brasilapi.com.br/api/ibge/municipios/v1/${sigla}`);
    if (!resp.ok) {
      throw new Error('Não foi possível consultar o IBGE agora. Digite o código manualmente.');
    }
    lista = (await resp.json()) as MunicipioIBGE[];
    cache.set(sigla, lista);
  }
  const achado = acharMunicipio(lista, cidade);
  if (!achado) {
    throw new Error(`Município "${cidade.trim()}" não encontrado em ${sigla}. Confira o nome.`);
  }
  return achado.codigo_ibge;
};
