const field = document.querySelector('input[type=search]');
const results = document.querySelector('#results');
const contents = document.querySelector('aside div');
field.addEventListener('input', () => {
  const query = field.value.trim().toLowerCase();
  const terms = query.split(/\s+/);
  results.replaceChildren();
  contents.hidden = !!query;
  if (!query) return;
  const matches = pages.filter(([url,title,body]) => terms.every(t => body.includes(t)));
  const rank = x => Number(x[1].toLowerCase().includes(query));
  matches.sort((a,b) => rank(b)-rank(a));
  const count = document.createElement('p');
  count.textContent = matches.length ? matches.length+' matches' : 'No matches. Try fewer words.';
  results.append(count);
  for(const [url,title] of matches) {
    const link = document.createElement('a');
    link.href = url;
    link.textContent = title;
    results.append(link);
  }
});
field.addEventListener('keydown', e => {
  if(e.key === 'Enter') results.querySelector('a')?.click();
  if(e.key === 'Escape') { field.value=''; field.dispatchEvent(new Event('input')); }
});
window.addEventListener('pageshow', () => field.dispatchEvent(new Event('input')));
