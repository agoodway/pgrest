# A to-many `!inner` embed that selects nothing only filters its parent, so PgRest compiles it
# as an EXISTS semijoin. Responses must match PostgREST in every shape, the ones that keep the
# lateral join included (embed limit, selected columns, to-one).
count = {"prefer", "count=exact"}

encode = fn path ->
  for <<byte <- path>>, into: "" do
    if byte in ?a..?z or byte in ?A..?Z or byte in ?0..?9 or byte in ~c"-._~!$&'()*+,;=:@/?%",
      do: <<byte>>,
      else: "%" <> Base.encode16(<<byte>>)
  end
end

for {name, path, opts} <- [
      {"selectless-filter",
       "/clients?select=id,projs:projects!inner()&projs.name=in.(IOS,OSX)&order=id", []},
      {"selectless-filter-none",
       "/clients?select=id,projs:projects!inner()&projs.name=eq.nothing&order=id", []},
      {"selectless-no-filter", "/clients?select=id,projects!inner()&order=id", []},
      {"two-aliases-intersection",
       "/clients?select=id,a:projects!inner(),b:projects!inner()&a.name=eq.Windows 7&b.name=eq.Windows 10&order=id",
       []},
      {"two-aliases-disjoint",
       "/clients?select=id,a:projects!inner(),b:projects!inner()&a.name=eq.Windows 7&b.name=eq.IOS&order=id",
       []},
      {"count-exact", "/clients?select=id,projs:projects!inner()&projs.name=eq.IOS&order=id",
       [headers: [count]]},
      {"count-exact-limit",
       "/projects?select=id,t:tasks!inner()&t.name=like.Code*&order=id&limit=2",
       [headers: [count]]},
      {"head-count-exact", "/clients?select=id,projs:projects!inner()&projs.name=eq.IOS&order=id",
       [method: "HEAD", headers: [count]]},
      {"logic-tree",
       "/clients?select=id,p:projects!inner()&p.or=(name.eq.IOS,and(name.eq.Windows 7,id.eq.1))&order=id",
       []},
      {"logic-tree-not",
       "/clients?select=id,p:projects!inner()&p.not.or=(name.eq.IOS,name.eq.OSX)&order=id", []},
      {"embed-is-null-column",
       "/clients?select=id,p:projects!inner()&p.client_id=is.null&order=id", []},
      {"embed-not-null-column",
       "/clients?select=id,p:projects!inner()&p.client_id=not.is.null&order=id", []},
      {"embed-limit-zero", "/clients?select=id,p:projects!inner()&p.limit=0&order=id", []},
      {"embed-offset-past-matches", "/clients?select=id,p:projects!inner()&p.offset=5&order=id",
       []},
      {"embed-offset-past-filtered-matches",
       "/clients?select=id,p:projects!inner()&p.name=eq.IOS&p.offset=1&order=id", []},
      {"nested-inner-with-columns",
       "/clients?select=id,p:projects!inner(id,t:tasks!inner())&p.t.name=eq.Code IOS&order=id&p.order=id",
       []},
      {"embed-limit-one", "/clients?select=id,p:projects!inner()&p.limit=1&p.order=id&order=id",
       []},
      {"embed-offset", "/clients?select=id,p:projects!inner()&p.offset=1&p.order=id&order=id",
       []},
      {"embed-order-only",
       "/clients?select=id,p:projects!inner()&p.order=name.desc&p.name=eq.IOS&order=id", []},
      {"selected-columns",
       "/clients?select=id,p:projects!inner(id)&p.name=eq.IOS&order=id&p.order=id", []},
      {"selected-count-aggregate",
       "/clients?select=id,p:projects!inner(count())&p.name=eq.IOS&order=id", []},
      {"nested-embeds-only",
       "/clients?select=id,p:projects!inner(t:tasks!inner())&p.t.name=eq.Code IOS&order=id", []},
      {"to-one", "/projects?select=id,c:clients!inner()&c.name=eq.Apple&order=id", []},
      {"m2m", "/users?select=id,t:tasks!inner()&t.name=like.Design*&order=id", []},
      {"m2m-count-exact", "/users?select=id,t:tasks!inner()&t.id=eq.5&order=id",
       [headers: [count]]},
      {"left-embed-unchanged", "/clients?select=id,projects()&projects.name=eq.IOS&order=id", []},
      {"embed-is-null-filter", "/clients?select=id,p:projects!inner()&p=is.null&order=id", []},
      {"with-root-filter", "/clients?select=id,p:projects!inner()&id=eq.2&p.name=eq.OSX", []}
    ] do
  Map.merge(%{id: "inner_embed_semijoin/#{name}", path: encode.(path)}, Map.new(opts))
end
