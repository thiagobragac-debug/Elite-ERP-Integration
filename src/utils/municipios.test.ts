import { describe, expect, it } from 'vitest';
import { sugerirMunicipios } from './municipios';

const l = ['Cáceres-MT', 'Caçapava-SP', 'Jataí-GO'];

describe('sugerirMunicipios', () => {
  it('ignora acento, respeita a UF e exige 3 letras', () => {
    expect(sugerirMunicipios(l, 'cac')).toEqual(['Cáceres-MT', 'Caçapava-SP']);
    expect(sugerirMunicipios(l, 'cac', 'mt')).toEqual(['Cáceres-MT']);
    expect(sugerirMunicipios(l, 'ca')).toEqual([]);
  });
});
