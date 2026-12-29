// Runs inside Ardia (`ardia browse script`). REQUEST is put in front of this file by x_posts.py.
// It only reads and scrolls a background tab of its own. It never clicks.
return await withTab(REQUEST.url, async p => {
  await p.locator('article').first().waitFor({ timeout: 20000 });
  // X leaves pictures empty in a background tab, but React already knows their addresses.
  await p.evaluate(() => {
    window.ktPicture = node => {
      let fiber = node?.[Object.keys(node).find(key => key.startsWith('__reactFiber$'))]
      for (let up = 0; fiber && up < 25; up++, fiber = fiber.return) {
        const { image, resourceId, src } = fiber.memoizedProps ?? {}
        const url = [image?.url, resourceId, src].find(value => /^https:\/\/pbs\.twimg\.com\//.test(value))
        if (url) return url
      }
      return null
    }
  })
  const collect = () => p.evaluate(() => [...document.querySelectorAll('article')].map(post => {
    const plain = node => (node?.innerText ?? '').replace(/(https?:\/\/)\s+/g, '$1') // X breaks its links
    const time = post.querySelector('time'), link = time?.closest('a')?.href
    if (!link) return null // an advertisement has no time
    const texts = [...post.querySelectorAll('[data-testid=tweetText]')]
    const names = post.querySelector('[data-testid=User-Name]')?.innerText.split('\n') ?? []
    const quoted = texts.find(text => text.closest('[role=link]'))
    const cover = post.querySelector('[data-testid=article-cover-image]')
    const images = [...post.querySelectorAll('a[href*="/photo/"], [data-testid=videoPlayer] video')].map(node => ({
      url: node.poster || ktPicture(node), video: node.tagName === 'VIDEO', quote: !!node.parentElement.closest('div[role=link]'),
    })).filter(image => image.url)
    return {
      images, id: link.match(/status\/(\d+)/)?.[1], handle: link.split('/')[3], author: names[0] ?? '', time: time.dateTime,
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
    const first = document.querySelector('a[href*="/article/"][href*="/media/"]')
    const cover = first && !body.contains(first) ? ktPicture(first) : null
    return [...(title ? [{ kind: 'title', text: title }] : []), ...(cover ? [{ kind: 'image', url: cover }] : []), ...[...body.querySelectorAll('[data-block=true]')].flatMap(block => {
      const pictures = [...block.querySelectorAll('a[href*="/media/"]')].map(ktPicture).filter(url => url)
      if (pictures.length) return pictures.map(url => ({ kind: 'image', url }))
      const code = block.querySelector('pre')
      return { kind: code ? 'code' : kind[block.tagName] ?? 'p', text: (code ?? block).innerText.trim() }
    }).filter(block => block.text || block.url)]
  })
  return { posts: [...found.values()].slice(0, REQUEST.limit), blocks }
})
