# VESC Packages

This repository contains packages that show up in the package store in VESC Tool. A VESC Package consists of:

* A description, which can include formatted text and images.
* An optional LispBM-script with optional includes.
	- The includes can also contain one or more compiled C libraries.
* An optional QML-file.

Packages can be pulled and updated from VESC Tool on demand, so their development does not have to be synchronized with the VESC Tool development. This is an advantage for package developers and maintainers as they can control how and when they make their releases. There is also no need for users to update their VESC Tool and firmware, they can just refresh the package store in VESC Tool and reinstall the updated package.

## Package Types

There are two types of packages:

* Applications
* Libraries

At the moment they are implemented in the same way, the only difference is the naming and how you are supposed to use them. If you create a package or library you should make that clear in your description.

### Applications

Application packages are intended to be installed and used either without configuration, or with a configuration GUI that they provide. That GUI can either be a QML-file or a custom configuration page in VESC Tool.

### Libraries

Library packages are intended to be building blocks to be used from LisbBM-scripts. All libraries in this repository can be imported in LispBM-scripts without the need for installation.

To declare a package as a library it should be placed in a directory that starts with the name **lib_**. That is enough to tell VESC Tool to list it under libraries and to disable the install button when it is selected.

Libraries work by providing one or more files that can be imported in LispBM-scripts. These files can be anything, but are typically either LispBM-scripts or compiled native code that can be loaded after importing it. To make these files available they need a LispBM-script that imports all files meant to be provided in the VESC-package. Other LispBM-scripts can then import the files imported in the VESC-package.

**Example**

The WS2812-library wants to provide the file **c_lib/ws2812/ws2812.bin**. Therefore it contains a lisp-script with the line

```clj
(import "c_lib/ws2812/ws2812.bin" 'ws2812)
```

which means that it imports that file under the label ws2812. Once the VESC Package is made this file is included in the package and thus available to other lisp-scripts that want to use it.

Other lisp-scripts can then import that file by addressing the label ws2812 in that package:

```clj
(import "pkg::ws2812@://vesc_packages/lib_ws2812/ws2812.vescpkg" 'ws2812)
```

Here the syntax means

**pkg::** - Import a file from a VESC Package  
**ws2812** - The label in that package is ws2812  
**@://vesc_packages/lib_ws2812/ws2812.vescpkg** - The path of that VESC Package

The **@**-sign is followed by a path to a package which can be any path on the local file system. The packages in this git-repository can be accessed from the base path **://vesc_packages/** (because they are loaded as a Qt resource there), which is what we have done here.

Once the file is imported in your lisp-script you can use it as usual, e.g. in this case by loading it as a native library:

```clj
(load-native-lib ws2812) ; Loading this library provides some extensions to control ws2812 addressable LEDs
```

**Note**

VESC Tool does not automatically refresh the packages, it uses the ones that are downloaded and cached from the archive the last time. To update the archive you can use the **Update Archive**-button from the VESC Packages-page in VESC Tool.

## Images in the description

The description is a Markdown file, and the images that it refers to become a part of the package when it is built. Put them in the directory of your package and use their path from the Markdown file:

```md
![Wiring of the display](assets/wiring.png)

<img src="assets/wiring.png" width="400">
```

* The second form sets the width. Images are never shown wider than the text.
* PNG, JPEG, GIF and SVG work everywhere. GIF animations show their first image.
* Images with a web address are downloaded when the package is built.
* Images that are wider than 1000 pixels are made smaller, as everybody downloads the images of all packages. SVG is a good choice for drawings, without style sheets, filters, markers and clipping, as Qt does not show those.
* Images are not written to the device when the package is installed.

This needs a package that is built with VESC Tool 8.00 or later. Earlier versions can install it, but they do not show the images.

## How to include your package

To include your package in VESC Tool you can make a pull request to this repository. Your pull request should include:

* A description of what your package does.
* Instructions on how to use it.
* If it contains compiled C libraries their source code must be included in the pull request under the GPL license (see the examples).

## Building

To build all packages in the repository, run (in the root directory):
```sh
make
```

If you make changes to the source files, it is important to run `make clean`, as `make` doesn't detect changes in files to regenerate them:
```sh
make clean
make
```

If you don't have `vesc_tool` in your path, you can specify the `vesc_tool` to use:
```sh
make clean
make VESC_TOOL=/path/to/vesc_tool
```

### Testing the package archive

To test the packages in VESC Tool on your computer before they are published, run
```sh
make clean
make install
```

This builds the package archive and uses it in place of the one that VESC Tool has downloaded. It needs VESC Tool 8.00 or later. If VESC Tool is open, press **Refresh** on the VESC Packages page afterwards. On Windows it has to be closed before `make install`.

The **Update Archive**-button in VESC Tool, or `vesc_tool --downloadPackageArchive`, gets the published archive back.

Packages that import a library with a path that starts with **://vesc_packages/** get it from the archive that VESC Tool has when they are built. After changing such a library, run the two commands twice to also get the new version in the packages that import it.

### Native libraries for the VESC Express

The build rules for VESC Express native libraries (see `c_libs/examples/express_extension`) use [RVfplib](https://github.com/pulp-platform/RVfplib) for soft-float support on the RISC-V targets. It is included as a git submodule, so it has to be initialized before building:
```sh
git submodule update --init
```

### Notes

* Make sure that you build a VESC Package file (\*.vescpkg) in the main directory of your package (e.g. euc/euc.vescpkg)
* Make sure to add your package to res_all.qrc in the root of the repository.
* Make sure all temporary files generated by your Makefiles are properly cleaned in the `clean` targets, otherwise you risk hard-to-debug failures of building from stale generated files.
* Test your .vescpkg-file before making a pull request!
