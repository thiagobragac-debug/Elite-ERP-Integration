const { createClient } = require('@supabase/supabase-js');
const supabase = createClient('https://nmirpozhgcoabcjwgvqk.supabase.co', process.env.VITE_SUPABASE_ANON_KEY);

async function testDelete() {
  const { data, error } = await supabase.rpc('get_triggers_test', {}); // Just to see if there's a trigger function
  console.log(data, error);
}

testDelete();
