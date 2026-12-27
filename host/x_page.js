// Runs inside Ardia (`ardia browse script`). REQUEST is put in front of this file by x_posts.py.
// It only reads and scrolls a background tab of its own. It never clicks.
return await withTab(REQUEST.url, async p => {
  await p.locator('article').first().waitFor({ timeout: 20000 });
  const collect = () => p.evaluate(() => [...document.querySelectorAll('article')].map(post => {
    const plain = node => (node?.innerText ?? '').replace(/(https?:\/\/)\s+/g, '$1') // X breaks its links
    const time = post.querySelector('time'), link = time?.closest('a')?.href
    if (!link) return null // an advertisement has no time
    const texts = [...post.querySelectorAll('[data-testid=tweetText]')]
    const names = post.querySelector('[data-testid=User-Name]')?.innerText.split('\n') ?? []
    const quoted = texts.find(text => text.closest('[role=link]'))
    const cover = post.querySelector('[data-testid=article-cover-image]')
    return {
      id: link.match(/status\/(\d+)/)?.[1], handle: link.split('/')[3], author: names[0] ?? '', time: time.dateTime,
      text: plain(texts.find(text => text !== quoted)), quote: plain(quoted),
      article: cover?.nextElementSibling?.innerText.trim().split('\n')[0] ?? '',
      media: !!post.querySelector('[data-testid=tweetPhoto], [data-testid=videoPlayer]'),
      more: !!post.querySelector('[data-testid=tweet-text-show-more-link]'),
    }
  }).filter(post => post?.id))
  const found = new Map()
  for (let still = 0; found.size < REQUEST.limit && still < 2;) {
    const before = found.size
    for (const post of await collect()) if (!found.has(post.id)) found.set(post.id, post)
    still = found.size === before ? still + 1 : 0
    if (REQUEST.one) break
    await p.evaluate(() => scrollBy(0, innerHeight * 1.5))
    await new Promise(done => setTimeout(done, 1200))
  }
  const blocks = !REQUEST.one ? [] : await p.evaluate(() => {
    const kind = { H1: 'h', H2: 'h', H3: 'h', LI: 'li' }
    const body = document.querySelector('[data-testid=longformRichTextComponent]')
    if (!body) return []
    const title = document.querySelector('[data-testid=twitter-article-title]')?.innerText
    return [...(title ? [{ kind: 'title', text: title }] : []), ...[...body.querySelectorAll('[data-block=true]')].map(block => {
      const code = block.querySelector('pre')
      return { kind: code ? 'code' : kind[block.tagName] ?? 'p', text: (code ?? block).innerText.trim() }
    }).filter(block => block.text)]
  })
  return { posts: [...found.values()].slice(0, REQUEST.limit), blocks }
})
