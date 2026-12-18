def post_url(title):
    slug = ""
    last_dash = False
    for ch in title.lower():
        if ch.isascii() and ch.isalnum():
            slug += ch
            last_dash = False
        elif not last_dash and slug:
            slug += "-"
            last_dash = True
    slug = slug.rstrip("-")
    return "/posts/" + slug
