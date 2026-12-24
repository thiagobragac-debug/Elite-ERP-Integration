import { describe, expect, it } from 'vitest';
import { montarEmail } from '../../supabase/functions/lead-aviso/mensagem';

describe('e-mail de novo contato do site (LAND-07)', () => {
  const lead = {
    id: '1',
    name: 'José\nBcc: x@y.z',
    email: 'jose@example.com',
    phone: '(34) 99999-0000',
    company_name: null,
    notes: '<img src=x onerror=alert(1)>\nlinha 2',
  };
  it('escapa o que veio do formulário e responde direto ao interessado', () => {
    const m = montarEmail(lead);
    expect(m.reply_to).toBe('jose@example.com');
    expect(m.subject).not.toContain('\n');
    expect(m.html).not.toContain('<img');
    expect(m.html).toContain('&lt;img src=x onerror=alert(1)&gt;<br>linha 2');
    expect(m.html).not.toContain('Fazenda ou empresa');
  });
});
