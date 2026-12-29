# Contributing

Send pull requests to the `develop` branch.

Before sending, run these checks with the engine `pleamar` and [pleamar-lint](https://github.com/morganorix/pleamar-lint):

```sh
pleamar --check menu.plm
pleamar --check lock.plm
pleamar --check curtain.plm
pleamar-lint --all
```

Set `PLEAMAR` to the path of the engine if it is not in your `PATH`.

The code conventions and the structure of the project are in [docs/architecture.md](docs/architecture.md) (in French).

Do not run `bin/lock` or `lock.plm` in your real session to try them: they lock it.
