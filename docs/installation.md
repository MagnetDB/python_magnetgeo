# Installation

## Stable release

To install Python Magnet Geometry, run this command in your terminal:

``` console
$ pip install python_magnetgeo
```

This is the preferred method to install Python Magnet Geometry, as it
will always install the most recent stable release.

The CATIA `.xls` export (`Helix.create_cut(format="CATIA")`,
`hcuts.catia_cut`) needs `xlwt`, which is an optional extra:

``` console
$ pip install "python_magnetgeo[catia]"
```

If you don\'t have [pip](https://pip.pypa.io) installed, this [Python
installation
guide](http://docs.python-guide.org/en/latest/starting/installation/)
can guide you through the process.

## From sources

The sources for Python Magnet Geometry can be downloaded from the
[Github repo](https://github.com/Trophime/python_magnetgeo).

You can either clone the public repository:

``` console
$ git clone git://github.com/Trophime/python_magnetgeo
```

Or download the
[tarball](https://github.com/Trophime/python_magnetgeo/tarball/master):

``` console
$ curl -OJL https://github.com/Trophime/python_magnetgeo/tarball/master
```

Once you have a copy of the source, you can install it with:

``` console
$ python setup.py install
```
