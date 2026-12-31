"""Isolated Mojo 1.3.0 compiler and stdlib compatibility layer for `moud`.

Every private Mojo compiler/stdlib hook used by `moud` is centralized in this
module so future toolchain upgrades only require updating `src/moud/_compat/`.
"""

from std.builtin._enum import EnumLike, __Enum
from std.builtin.globals import global_constant
from std.builtin.rebind import downcast
from std.builtin.tuple import __TupleLike
from std.builtin.variadics import ParameterList, TypeList
from std.reflection import reflect


# ===-----------------------------------------------------------------------===#
# Optional[T] / OptionalReg[T] comptime & zero-copy helpers
# ===-----------------------------------------------------------------------===#


def is_optional_type[T: AnyType]() -> Bool:
    """Return True if `T` is `Optional[...]` or `OptionalReg[...]`."""
    comptime if conforms_to(T, EnumLike):
        comptime base = reflect[T].base_name()
        return base == "Optional" or base == "OptionalReg"
    else:
        return False


comptime OptionalSomeTuple[T: EnumLike] = TypeList[
    Trait=AnyType, T._enum_case_types
]()[1]

comptime OptionalInner[T: EnumLike] = TypeList[
    Trait=AnyType,
    downcast[OptionalSomeTuple[T], __TupleLike].__element_types,
]()[0]


@inline(.always)
def optional_is_some[T: EnumLike](value: T) -> Bool:
    """Return True if an `Optional` / `OptionalReg` value holds `.some(...)`."""
    return value._get_enum_discriminant() == 1


@inline(.always)
def optional_some_ref[
    T: EnumLike
](ref value: T) -> Pointer[OptionalInner[T], origin_of(value)]:
    """Return an origin-tracked pointer to the inner value of a `.some` `Optional`.

    SAFETY: Caller must ensure `optional_is_some(value)` is True and `T` is an
    `Optional` / `OptionalReg` type whose case 1 payload is a 1-element `Tuple`.
    """
    comptime SomeTuple = OptionalSomeTuple[T]
    comptime assert conforms_to(
        SomeTuple, __TupleLike
    ), "Optional Some payload must be a Tuple"
    comptime InnerTypes = TypeList[
        Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
    ]()
    comptime assert (
        SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
    ), "Optional Some payload must be a single-element Tuple"
    ref payload = value._unsafe_get_enum_payload[1]()
    return Pointer(to=payload[0]).unsafe_origin_cast[origin_of(value)]()


@inline(.always)
def visit_optional[
    T: EnumLike,
    F: def(OptionalInner[T]) -> None,
](value: T, f: F):
    """Invoke unified closure `f(inner)` if `value` is `.some`, with zero copies.
    """
    if optional_is_some(value):
        comptime SomeTuple = OptionalSomeTuple[T]
        comptime assert conforms_to(
            SomeTuple, __TupleLike
        ), "Optional Some payload must be a Tuple"
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        ), "Optional Some payload must be a single-element Tuple"
        # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
        ref payload = value._unsafe_get_enum_payload[1]()
        f(payload[0])


# ===-----------------------------------------------------------------------===#
# Dict key/value reflection helpers (isolated for unified-closure _DictVisit)
# ===-----------------------------------------------------------------------===#

comptime DictEntryType[DictT: Iterable] = downcast[
    reflect[DictT.IteratorType[origin_of()]].FieldAt[0].T, Iterator
].Element

comptime DictKeyType[DictT: Iterable] = reflect[DictEntryType[DictT]].FieldAt[
    1
].T

comptime DictValType[DictT: Iterable] = reflect[DictEntryType[DictT]].FieldAt[
    2
].T
