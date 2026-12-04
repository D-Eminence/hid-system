import { Transform } from 'class-transformer';
import { IsBoolean, IsString, registerDecorator } from 'class-validator';

const trim = ({ value }: { value: unknown }) => typeof value === 'string' ? value.trim() : value;

/**
 * A length counted as 0178 counts it: in Unicode code points (PostgreSQL's length() of text), not in UTF-16 units
 * and not as class-validator's MinLength/MaxLength count (they leave out the variation selectors U+FE0E and U+FE0F,
 * so a reason of five "✔️" is 10 here and in the database but 5 there).
 */
function CodePointLength(min: number, max: number): PropertyDecorator {
  return (target: object, propertyName: string | symbol) => registerDecorator({
    name: 'codePointLength', target: target.constructor, propertyName: String(propertyName),
    options: { message: `$property must be ${min} to ${max} characters` },
    validator: {
      validate: (value: unknown) => {
        if (typeof value !== 'string') return false;
        const length = [...value].length;
        return length >= min && length <= max;
      },
    },
  });
}

/**
 * Switch One-person lab (owner decision 33.3, migration 0178): the target state and a typed reason of 10 to 500
 * characters after trimming (JavaScript's trim, the whitespace 0178's setter trims too), counted in characters (code
 * points) as the setter counts them.
 */
export class SetOnePersonLabDto {
  @IsBoolean()
  enabled!: boolean;

  @Transform(trim) @IsString() @CodePointLength(10, 500)
  reason!: string;
}
